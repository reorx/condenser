import { useEffect } from 'react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { cleanup, render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';

import { t } from '@/lib/i18n';
import type { TimelineItem, TimelinePage } from '@/lib/types';

vi.mock('@/lib/api', () => ({
  api: {
    messagePreviews: vi.fn().mockResolvedValue([]),
    urlPreview: vi.fn().mockResolvedValue(null),
    messageStats: vi.fn().mockResolvedValue({ views: null, forwards: null, reactions: [] }),
    listSubscriptions: vi
      .fn()
      .mockResolvedValue([
        { channel_id: 1, enabled: true, backfill_done: true, title: 'Tech', username: 'tech', unread: 0 },
      ]),
    getAppMeta: vi.fn().mockResolvedValue({ schema_version: 6, backfill_days: 7, forward_channel: null }),
    hideItem: vi.fn().mockResolvedValue({ ok: true }),
    unhideItem: vi.fn().mockResolvedValue({ ok: true }),
    saveRecord: vi.fn().mockResolvedValue({ ok: true }),
    deleteRecord: vi.fn().mockResolvedValue({ ok: true }),
    forwardItem: vi.fn().mockResolvedValue({ status: 'ok', mode: 'quote', link: 'https://t.me/mych/9' }),
  },
  errorMessage: (_e: unknown, fallback: string) => fallback,
  channelAvatarUrl: (id: number) => `/api/channels/${id}/avatar`,
  mediaUrl: () => '/media',
  previewImageUrl: (u: string) => u,
}));
vi.mock('sonner', () => ({
  toast: Object.assign(vi.fn(), { success: vi.fn(), error: vi.fn(), info: vi.fn() }),
}));

import { toast } from 'sonner';
import { api } from '@/lib/api';
import { ItemDetailPaneProvider, useItemDetailPane } from '@/lib/itemDetailPane';
import { ItemDetailPane } from './ItemDetailPane';

const tgItem: TimelineItem = {
  source: 'telegram',
  key: 'tg:1:10',
  datetime: '2026-06-01T12:01:00Z',
  is_read: false,
  is_saved: false,
  telegram: {
    id: 10,
    channel_id: 1,
    date: '2026-06-01T12:01:00+00:00',
    is_edited: false,
    edit_date: null,
    sender_id: null,
    sender_name: null,
    text: 'hello world',
    is_album: false,
    grouped_id: null,
    media_items: [],
    webpage: null,
    is_forwarded: false,
    forward_info: null,
    views: null,
    forwards_count: null,
    replies_count: null,
    raw_message_ids: [10],
  },
};

const hnItem: TimelineItem = {
  source: 'hn',
  key: 'hn:101',
  datetime: '2026-06-01T12:05:00Z',
  is_read: false,
  is_saved: false,
  hn: {
    id: 101,
    title: 'A story',
    url: 'https://ex.com/101',
    domain: 'ex.com',
    author: 'alice',
    type: 'story',
    text: null,
    submitted_at: '2026-06-01T11:00:00Z',
    first_seen_at: '2026-06-01T12:05:00Z',
    qualified_at: '2026-06-01T13:05:00Z',
    score: 42,
    comments_count: 7,
    day_rank: 1,
    peak_rank: 3,
    backfilled: false,
    preview: {
      url: 'https://ex.com/101',
      title: 'Og title',
      description: null,
      image: null,
      site_name: null,
      source: 'fetched',
      tg_image_message_id: null,
      error: null,
    },
    summary: null,
  },
};

function Opener({ item }: { item: TimelineItem }) {
  const { openPane } = useItemDetailPane();
  // eslint-disable-next-line react-hooks/exhaustive-deps
  useEffect(() => openPane(item), []);
  return null;
}

function renderPane(item: TimelineItem) {
  const qc = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  const page: TimelinePage = { items: [tgItem, hnItem], next_cursor: null, end_cursor: null, head_cursor: null };
  qc.setQueryData(['timeline', 'all'], { pages: [page], pageParams: [null] });
  render(
    <QueryClientProvider client={qc}>
      <ItemDetailPaneProvider>
        <Opener item={item} />
        <ItemDetailPane />
      </ItemDetailPaneProvider>
    </QueryClientProvider>,
  );
  return qc;
}

describe('ItemDetailPane', () => {
  beforeEach(() => {
    vi.mocked(api.hideItem).mockClear();
    vi.mocked(api.saveRecord).mockClear();
    vi.mocked(api.deleteRecord).mockClear();
    vi.mocked(toast).mockClear();
    vi.mocked(toast.info).mockClear();
    vi.mocked(api.getAppMeta).mockResolvedValue({ schema_version: 6, backfill_days: 7, forward_channel: null });
  });

  it('renders the 条目详情 title and the TG item info', async () => {
    renderPane(tgItem);
    expect(screen.getByText(t('detail:title'))).toBeInTheDocument();
    // channel resolved from subscriptions
    expect(await screen.findByText('Tech')).toBeInTheDocument();
    // full publish time is shown
    expect(screen.getByText(/2026年6月1日/)).toBeInTheDocument();
    expect(screen.getByRole('button', { name: t('detail:actions.hide') })).toBeInTheDocument();
  });

  it('hide posts the key, drops the item from timeline caches, closes, and offers undo', async () => {
    const qc = renderPane(tgItem);
    await userEvent.setup().click(screen.getByRole('button', { name: t('detail:actions.hide') }));

    await waitFor(() => expect(api.hideItem).toHaveBeenCalledWith('tg:1:10'));
    const cached = qc.getQueryData<{ pages: TimelinePage[] }>(['timeline', 'all'])!;
    expect(cached.pages[0].items.map((it) => it.key)).toEqual(['hn:101']);
    await waitFor(() => expect(screen.queryByText(t('detail:title'))).not.toBeInTheDocument());
    expect(toast).toHaveBeenCalledWith(t('detail:actions.hidden'), expect.objectContaining({ action: expect.anything() }));
  });

  it('renders HN story details and hides by story key', async () => {
    renderPane(hnItem);
    expect(screen.getByText('alice')).toBeInTheDocument();
    expect(screen.getByText(/42/)).toBeInTheDocument();

    await userEvent.setup().click(screen.getByRole('button', { name: t('detail:actions.hide') }));
    await waitFor(() => expect(api.hideItem).toHaveBeenCalledWith('hn:101'));
  });

  it('separates when a story hit the front page from when it was let in', async () => {
    // Two different instants, and the gap between them is what the story spent
    // earning its slot — the pane is the only place a reader can see it.
    renderPane(hnItem);
    expect(screen.getByText(t('detail:label.frontPageAt'))).toBeInTheDocument();
    expect(screen.getByText(t('detail:label.includedAt'))).toBeInTheDocument();
    expect(screen.getByText(t('detail:value.dailyRank', { rank: 1 }))).toBeInTheDocument();
  });

  it('omits the admission row for a story that was never admitted', async () => {
    // Search reaches these; the archive timestamp is all they have.
    renderPane({ ...hnItem, hn: { ...hnItem.hn!, qualified_at: null, day_rank: null } });
    expect(screen.getByText(t('detail:label.frontPageAt'))).toBeInTheDocument();
    expect(screen.queryByText(t('detail:label.includedAt'))).not.toBeInTheDocument();
  });

  it('shows the AI summary of a story once — the body block, not an info row too — and nothing without one', async () => {
    renderPane({ ...hnItem, hn: { ...hnItem.hn!, summary: '文章讲了 X。讨论认为 Y。' } });
    // `getByText` throws on a second match: the same words twice in one drawer
    // is what the info row used to cause.
    expect(screen.getByText('文章讲了 X。讨论认为 Y。')).toBeInTheDocument();
    expect(screen.getByText(t('timeline:card.aiSummary'))).toBeInTheDocument();
    cleanup();
    renderPane(hnItem);
    expect(screen.queryByText(t('timeline:card.aiSummary'))).not.toBeInTheDocument();
  });

  it('saves by key and flips the label, then unsaves on a second click', async () => {
    renderPane(hnItem);
    const user = userEvent.setup();

    await user.click(screen.getByRole('button', { name: t('detail:actions.save') }));
    await waitFor(() => expect(api.saveRecord).toHaveBeenCalledWith('hn:101'));

    // The context holds a snapshot, so the pane mirrors its own mutation locally.
    await user.click(await screen.findByRole('button', { name: t('detail:actions.saved') }));
    await waitFor(() => expect(api.deleteRecord).toHaveBeenCalledWith('hn:101'));
  });

  it('drops a stale save override when the item is reopened after an out-of-band change', async () => {
    // The pane is mounted once for the app's lifetime, so an override left over from a
    // previous session must not survive into the next one — every card carries its own
    // bookmark button, and it can have flipped the item while the pane was closed.
    function Controls() {
      const { openPane } = useItemDetailPane();
      // a fresh envelope each time, the way an updated cache hands one over
      return <button onClick={() => openPane({ ...hnItem })}>打开</button>;
    }
    const qc = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={qc}>
        <ItemDetailPaneProvider>
          <Controls />
          <ItemDetailPane />
        </ItemDetailPaneProvider>
      </QueryClientProvider>,
    );
    const user = userEvent.setup();

    await user.click(screen.getByRole('button', { name: '打开' }));
    await user.click(await screen.findByRole('button', { name: t('detail:actions.save') }));
    await screen.findByRole('button', { name: t('detail:actions.saved') });

    await user.click(screen.getByRole('button', { name: t('close') }));
    await user.click(await screen.findByRole('button', { name: '打开' }));

    expect(await screen.findByRole('button', { name: t('detail:actions.save') })).toBeInTheDocument();
  });

  it('offers forward on every source, pointing at Settings when no target is configured', async () => {
    renderPane(hnItem);

    await userEvent.setup().click(screen.getByRole('button', { name: t('detail:actions.forward') }));

    await waitFor(() => expect(toast.info).toHaveBeenCalled());
    expect(screen.queryByText(t('detail:forward.title'))).not.toBeInTheDocument();
  });

  it('opens the forward dialog for a non-TG item once a target channel exists', async () => {
    vi.mocked(api.getAppMeta).mockResolvedValue({
      schema_version: 6,
      backfill_days: 7,
      forward_channel: '@mych',
    });
    renderPane(hnItem);

    await userEvent.setup().click(await screen.findByRole('button', { name: t('detail:actions.forward') }));

    expect(await screen.findByText(t('detail:forward.title'))).toBeInTheDocument();
  });
});
