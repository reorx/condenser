import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { act, render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { MemoryRouter } from 'react-router-dom';
import type { ReactNode } from 'react';

vi.mock('@/lib/api', () => ({
  api: {
    getAppMeta: vi.fn(),
    patchAppMeta: vi.fn(),
    tgStatus: vi.fn().mockResolvedValue({ status: 'authorized', phone: '+1' }),
    listDevices: vi.fn().mockResolvedValue([]),
  },
  errorMessage: (_e: unknown, fallback: string) => fallback,
}));

// jsdom has no matchMedia; ThemeProvider reads the system scheme through it
vi.stubGlobal(
  'matchMedia',
  vi.fn().mockReturnValue({ matches: false, addEventListener: vi.fn(), removeEventListener: vi.fn() }),
);

import { api } from '@/lib/api';
import { t } from '@/lib/i18n';
import { LANGUAGE_STORAGE_KEY } from '@/lib/language';
import { type Language, OPEN_LANGUAGES } from '@/lib/openLanguages';
import { ThemeProvider } from '@/lib/theme';
import { UnreadIndicatorProvider } from '@/lib/unreadIndicator';
import { BRIDGE_NS, PAGE_NS, PROTOCOL_VERSION, listenToBridge, resetForTests } from '@/lib/vibeReader';

import { SettingsDialog } from './SettingsDialog';

function renderDialog() {
  const qc = new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } });
  const ui: ReactNode = (
    <QueryClientProvider client={qc}>
      <ThemeProvider>
        <UnreadIndicatorProvider>
          <MemoryRouter>
            <SettingsDialog open onOpenChange={() => {}} />
          </MemoryRouter>
        </UnreadIndicatorProvider>
      </ThemeProvider>
    </QueryClientProvider>
  );
  return render(ui);
}

const meta = (languages: string[]) => ({
  schema_version: 12,
  backfill_days: 7,
  forward_channel: null,
  languages,
  content_language: 'zh' as const,
});

describe('SettingsDialog Telegram section', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(api.getAppMeta).mockResolvedValue(meta([]));
  });

  it('shows the phone and a disconnect action when connected', async () => {
    vi.mocked(api.tgStatus).mockResolvedValue({ status: 'authorized', phone: '+8613800000000' });
    renderDialog();

    expect(await screen.findByText('+8613800000000')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: t('settings:telegram.disconnect') })).toBeInTheDocument();
  });

  // The gate stopped forcing the Telegram login on a multi-source install, so this
  // is the only remaining way in — without it an HN-only install could never
  // connect Telegram at all.
  it('offers the way in when Telegram is not connected', async () => {
    vi.mocked(api.tgStatus).mockResolvedValue({ status: 'unauthorized' });
    renderDialog();

    const link = await screen.findByRole('link', { name: t('settings:telegram.connect') });
    expect(link).toHaveAttribute('href', '/connect-telegram');
    expect(screen.queryByRole('button', { name: t('settings:telegram.disconnect') })).not.toBeInTheDocument();
  });
});

describe('SettingsDialog 语言 section', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(api.patchAppMeta).mockResolvedValue(meta(['zh']));
  });

  it('selecting a language PATCHes the whole new list', async () => {
    vi.mocked(api.getAppMeta).mockResolvedValue(meta(['zh']));
    renderDialog();

    await userEvent.click(await screen.findByRole('checkbox', { name: t('languageName.en') }));

    await waitFor(() => expect(api.patchAppMeta).toHaveBeenCalledWith({ languages: ['zh', 'en'] }));
  });

  it('deselecting removes only that language', async () => {
    vi.mocked(api.getAppMeta).mockResolvedValue(meta(['zh', 'en']));
    renderDialog();

    await userEvent.click(await screen.findByRole('checkbox', { name: t('languageName.zh') }));

    await waitFor(() => expect(api.patchAppMeta).toHaveBeenCalledWith({ languages: ['en'] }));
  });

  it('reflects the stored selection', async () => {
    vi.mocked(api.getAppMeta).mockResolvedValue(meta(['ja']));
    renderDialog();

    // findBy + checked waits out the app-meta fetch (all pills start unchecked)
    expect(await screen.findByRole('checkbox', { name: t('languageName.ja'), checked: true })).toBeInTheDocument();
    expect(screen.getByRole('checkbox', { name: t('languageName.zh') })).toHaveAttribute('aria-checked', 'false');
  });
});

describe('SettingsDialog Vibe Reader section', () => {
  let offBridge: () => void;
  let posted: unknown[];

  function fromBridge(msg: Record<string, unknown>) {
    act(() => {
      window.dispatchEvent(
        new MessageEvent('message', { data: { ns: BRIDGE_NS, v: PROTOCOL_VERSION, ...msg }, source: window }),
      );
    });
  }

  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(api.getAppMeta).mockResolvedValue(meta([]));
    resetForTests();
    posted = [];
    vi.spyOn(window, 'postMessage').mockImplementation((m: unknown) => {
      posted.push(m);
    });
    offBridge = listenToBridge();
  });

  afterEach(() => {
    offBridge();
    vi.restoreAllMocks();
  });

  it('says no extension was detected and keeps the switch disabled', async () => {
    renderDialog();
    expect(await screen.findByText(t('settings:vibeReader.notDetected'))).toBeInTheDocument();
    expect(screen.getByRole('switch', { name: t('settings:vibeReader.switchLabel') })).toBeDisabled();
  });

  // The switch only asks; the extension answers with vibe-reader:link. Until it
  // does, the switch stays where the extension last said it was.
  it('mirrors the bridge and asks the extension to flip the link', async () => {
    renderDialog();
    fromBridge({ type: 'vibe-reader:hello', linked: false });
    expect(await screen.findByText(t('settings:vibeReader.unlinked'))).toBeInTheDocument();
    const sw = screen.getByRole('switch', { name: t('settings:vibeReader.switchLabel') });
    expect(sw).toBeEnabled();

    await userEvent.click(sw);
    expect(posted).toContainEqual({ ns: PAGE_NS, v: PROTOCOL_VERSION, type: 'condenser:set-link', linked: true });
    expect(sw).toHaveAttribute('aria-checked', 'false');

    fromBridge({ type: 'vibe-reader:link', linked: true });
    expect(await screen.findByText(t('settings:vibeReader.linked'))).toBeInTheDocument();
    expect(sw).toHaveAttribute('aria-checked', 'true');
  });

  it('goes back to "no extension" when the sidepanel closes — not to a phantom version mismatch', async () => {
    renderDialog();
    fromBridge({ type: 'vibe-reader:hello', linked: true });
    expect(await screen.findByText(t('settings:vibeReader.linked'))).toBeInTheDocument();
    fromBridge({ type: 'vibe-reader:bye' });
    expect(await screen.findByText(t('settings:vibeReader.notDetected'))).toBeInTheDocument();
    expect(screen.getByRole('switch', { name: t('settings:vibeReader.switchLabel') })).toBeDisabled();
  });

  it('names a protocol mismatch instead of offering a switch that cannot work', async () => {
    renderDialog();
    fromBridge({ type: 'vibe-reader:hello', linked: true, v: PROTOCOL_VERSION + 1 });
    expect(await screen.findByText(t('settings:vibeReader.versionMismatch', { version: PROTOCOL_VERSION + 1 }))).toBeInTheDocument();
    expect(screen.getByRole('switch', { name: t('settings:vibeReader.switchLabel') })).toBeDisabled();
  });
});

describe('SettingsDialog display and content language', () => {
  const open = OPEN_LANGUAGES as Language[];
  const closed = [...open];
  const reload = vi.fn();

  beforeEach(() => {
    vi.clearAllMocks();
    localStorage.removeItem(LANGUAGE_STORAGE_KEY);
    vi.mocked(api.getAppMeta).mockResolvedValue(meta([]));
    vi.stubGlobal('location', { ...window.location, reload });
  });

  afterEach(() => {
    open.splice(0, open.length, ...closed);
    vi.stubGlobal('location', window.location);
  });

  it('offers neither while Chinese is the only open language', () => {
    open.splice(0, open.length, 'zh');
    renderDialog();
    expect(screen.queryByText(t('settings:displayLanguage.title'))).toBeNull();
    expect(screen.queryByText(t('settings:contentLanguage.title'))).toBeNull();
    expect(screen.getByText(t('settings:tweetLanguage.title'))).toBeInTheDocument();
  });

  it('stores the display language on this device and reloads', async () => {
    open.splice(0, open.length, 'zh', 'en');
    renderDialog();
    const section = screen.getByText(t('settings:displayLanguage.title')).parentElement!;
    await userEvent.click(within(section).getByRole('button', { name: t('displayLanguageName.en') }));
    expect(localStorage.getItem(LANGUAGE_STORAGE_KEY)).toBe('en');
    expect(reload).toHaveBeenCalledOnce();
  });

  it('saves the content language on the server', async () => {
    open.splice(0, open.length, 'zh', 'en');
    vi.mocked(api.patchAppMeta).mockResolvedValue(meta([]));
    renderDialog();
    const section = screen.getByText(t('settings:contentLanguage.title')).parentElement!;
    await userEvent.click(within(section).getByRole('button', { name: t('displayLanguageName.en') }));
    expect(api.patchAppMeta).toHaveBeenCalledWith({ content_language: 'en' });
    expect(reload).not.toHaveBeenCalled();
  });
});
