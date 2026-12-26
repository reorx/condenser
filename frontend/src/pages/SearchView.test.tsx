import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { act, fireEvent, render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { MemoryRouter, Route, Routes, useLocation } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

import { ItemDetailPaneProvider } from '@/lib/itemDetailPane';
import { SearchView } from '@/pages/SearchView';

const searchCalls: URLSearchParams[] = [];

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
}

/** The two endpoints the page reads: the search itself, and the source tree the
 *  scope menu is built from. */
function stubFetch(firstStatus: number) {
  return vi.fn(async (input: RequestInfo | URL) => {
    const url = new URL(String(input), 'http://localhost');
    if (url.pathname === '/api/search') {
      searchCalls.push(url.searchParams);
      if (firstStatus !== 200 && searchCalls.length === 1) return json({ detail: 'Invalid request' }, firstStatus);
      return json({ items: [], total: 0, has_more: false });
    }
    if (url.pathname === '/api/sources') {
      return json([
        { source: 'telegram', subscriptions: [{ channel_id: 42, name: 'Alpha', enabled: true, unread: 0 }] },
      ]);
    }
    return json([]);
  });
}

/** Echoes the query string, so "the URL is the state" is testable rather than asserted. */
function LocationProbe() {
  return <div data-testid="location">{useLocation().search}</div>;
}

let client: QueryClient;

function setup(url = '/search', firstStatus = 200) {
  vi.stubGlobal('fetch', stubFetch(firstStatus));
  client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  render(
    <QueryClientProvider client={client}>
      <MemoryRouter initialEntries={[url]}>
        <ItemDetailPaneProvider>
          <Routes>
            <Route path="/search" element={<SearchView />} />
          </Routes>
        </ItemDetailPaneProvider>
        <LocationProbe />
      </MemoryRouter>
    </QueryClientProvider>,
  );
  return userEvent.setup();
}

const box = () => screen.getByRole('textbox', { name: /search/i });
const location = () => new URLSearchParams(screen.getByTestId('location').textContent ?? '');
const lastCall = () => searchCalls.at(-1);
const advance = (ms: number) => act(() => vi.advanceTimersByTimeAsync(ms));

beforeEach(() => {
  searchCalls.length = 0;
});

afterEach(() => {
  client.clear();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('SearchView', () => {
  it('commits once 300ms after the last character and clears back to the prompt', async () => {
    vi.useFakeTimers();
    setup();
    expect(screen.getByText(/search across telegram/i)).toBeInTheDocument();
    expect(screen.queryByText(/no matches/i)).not.toBeInTheDocument();

    fireEvent.change(box(), { target: { value: '模' } });
    await advance(200);
    fireEvent.change(box(), { target: { value: '模型' } });
    await advance(299);
    expect(searchCalls).toHaveLength(0);
    expect(location().has('q')).toBe(false);
    await advance(1);
    expect(searchCalls.map((p) => p.get('q'))).toEqual(['模型']);
    expect(location().get('q')).toBe('模型');

    fireEvent.click(screen.getByRole('button', { name: /clear search/i }));
    await advance(300);
    expect(screen.getByText(/search across telegram/i)).toBeInTheDocument();
    expect(location().has('q')).toBe(false);
    expect(searchCalls).toHaveLength(1);
  });

  it('keeps filters in the request and omits defaults from the share link', async () => {
    const user = setup('/search?q=rust');
    await user.click(screen.getByRole('button', { name: 'Unread' }));
    await waitFor(() => expect(lastCall()?.get('status')).toBe('unread'));
    await user.click(screen.getByRole('button', { name: 'Newest' }));
    await waitFor(() => expect(lastCall()?.get('sort')).toBe('relevance'));
    expect(lastCall()?.get('status')).toBe('unread');
    expect(location().get('status')).toBe('unread');
    expect(location().get('sort')).toBe('relevance');

    await user.click(screen.getByRole('button', { name: 'All' }));
    await user.click(screen.getByRole('button', { name: 'Relevance' }));
    await waitFor(() => expect(lastCall()?.get('sort')).toBe('recent'));
    expect(lastCall()?.has('status')).toBe(false);
    expect(location().toString()).toBe('q=rust');
  });

  it('sends the selected Telegram channel as channel_id', async () => {
    const user = setup('/search?q=rust');
    await user.click(screen.getByRole('button', { name: /all sources/i }));
    await user.click(await screen.findByRole('menuitem', { name: /alpha/i }));
    await waitFor(() => expect(lastCall()?.get('channel_id')).toBe('42'));
    expect(lastCall()?.get('source')).toBe('telegram');
    expect(lastCall()?.has('feed')).toBe(false);
    expect(location().get('source')).toBe('telegram');
    expect(location().get('sub')).toBe('42');
  });

  const feed = 'https://example.org/posts?tag=mac&lang=zh';
  it.each([
    ['', null, null],
    ['&sub=12345', null, null],
    ['&source=hn', 'hn', null],
    ['&source=hn&sub=front', 'hn', null],
    ['&source=x&sub=foryou', 'x', 'foryou'],
    [`&source=rss&sub=${encodeURIComponent(feed)}`, 'rss', feed],
  ])('restores the scope from /search?q=rust%s', async (scope, source, expectedFeed) => {
    setup(`/search?q=rust${scope}`);
    expect(box()).toHaveValue('rust');
    await screen.findByText(/no matches/i);
    expect(searchCalls).toHaveLength(1);
    const [request] = searchCalls;
    expect(request.get('q')).toBe('rust');
    expect(request.get('source')).toBe(source);
    expect(request.get('feed')).toBe(expectedFeed);
    expect(request.has('channel_id')).toBe(false);
  });

  it('explains punctuation-only input without offering a retry', async () => {
    setup('/search?q=!!!', 422);
    expect(await screen.findByText('Nothing searchable in that query.')).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Retry' })).toBeNull();
  });

  it('retries the same search after a server error and shows the empty result', async () => {
    const user = setup('/search?q=rust', 503);
    expect(await screen.findByText('Search failed.')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Retry' }));
    expect(await screen.findByText(/no matches/i)).toBeInTheDocument();
    expect(searchCalls.map((p) => p.get('q'))).toEqual(['rust', 'rust']);
    expect(screen.queryByRole('button', { name: 'Retry' })).toBeNull();
  });
});
