// The "Vibe Reader detected — link up?" toast (plan 2026-09-02 §2.2). Rendered
// against the real sonner Toaster so the actions are the buttons a reader clicks.
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act, fireEvent, render, screen } from '@testing-library/react';
import { Toaster } from 'sonner';

import { t } from '@/lib/i18n';
import { BRIDGE_NS, PAGE_NS, PROTOCOL_VERSION, listenToBridge, resetForTests } from '@/lib/vibeReader';

import { VIBE_READER_PROMPT_KEY, VibeReaderPrompt } from './VibeReaderPrompt';

async function fromBridge(msg: Record<string, unknown>) {
  act(() => {
    window.dispatchEvent(
      new MessageEvent('message', {
        data: { ns: BRIDGE_NS, v: PROTOCOL_VERSION, ...msg },
        origin: window.location.origin,
        source: window,
      }),
    );
  });
  // Sonner queues the toast on a zero-delay timer. Leave its 15s lifetime intact.
  await act(() => vi.advanceTimersByTimeAsync(0));
}

let posted: unknown[];
let offBridge: () => void;

beforeEach(() => {
  vi.useFakeTimers();
  localStorage.clear();
  resetForTests();
  posted = [];
  vi.spyOn(window, 'postMessage').mockImplementation((msg: unknown) => {
    posted.push(msg);
  });
  offBridge = listenToBridge();
});

afterEach(() => {
  offBridge();
  vi.useRealTimers();
  vi.restoreAllMocks();
});

function renderPrompt() {
  return render(
    <>
      <VibeReaderPrompt />
      <Toaster />
    </>,
  );
}

describe('VibeReaderPrompt', () => {
  it('shows nothing until the bridge says hello', () => {
    renderPrompt();
    expect(screen.queryByText(t('shell:vibeReader.promptTitle'))).toBeNull();
  });

  it('prompts on the first hello when the link is off', async () => {
    renderPrompt();
    await fromBridge({ type: 'vibe-reader:hello', linked: false });
    expect(screen.getByText(t('shell:vibeReader.promptTitle'))).toBeInTheDocument();
    expect(screen.getByRole('button', { name: t('shell:vibeReader.promptEnable') })).toBeInTheDocument();
    expect(screen.getByRole('button', { name: t('shell:vibeReader.promptDismiss') })).toBeInTheDocument();
  });

  it('开启 asks the extension to link — the toast does not flip the state itself', async () => {
    renderPrompt();
    await fromBridge({ type: 'vibe-reader:hello', linked: false });
    fireEvent.click(screen.getByRole('button', { name: t('shell:vibeReader.promptEnable') }));
    expect(posted).toContainEqual({ ns: PAGE_NS, v: PROTOCOL_VERSION, type: 'condenser:set-link', linked: true });
    expect(localStorage.getItem(VIBE_READER_PROMPT_KEY)).toBeNull();
  });

  it('不再提示 remembers the dismissal, and a fresh mount no longer prompts', async () => {
    const first = renderPrompt();
    await fromBridge({ type: 'vibe-reader:hello', linked: false });
    fireEvent.click(screen.getByRole('button', { name: t('shell:vibeReader.promptDismiss') }));
    expect(localStorage.getItem(VIBE_READER_PROMPT_KEY)).toBe('dismissed');
    expect(posted.find((m) => (m as { type: string }).type === 'condenser:set-link')).toBeUndefined();
    first.unmount();

    resetForTests();
    renderPrompt();
    await fromBridge({ type: 'vibe-reader:hello', linked: false });
    expect(screen.queryByText(t('shell:vibeReader.promptTitle'))).toBeNull();
  });

  it('does not prompt when the extension reports the link already on', async () => {
    renderPrompt();
    await fromBridge({ type: 'vibe-reader:hello', linked: true });
    expect(screen.queryByText(t('shell:vibeReader.promptTitle'))).toBeNull();
  });

  it('prompts once per page load even if the bridge reconnects', async () => {
    renderPrompt();
    await fromBridge({ type: 'vibe-reader:hello', linked: false });
    screen.getByText(t('shell:vibeReader.promptTitle'));
    await fromBridge({ type: 'vibe-reader:bye' });
    await fromBridge({ type: 'vibe-reader:hello', linked: false });
    expect(screen.getAllByText(t('shell:vibeReader.promptTitle'))).toHaveLength(1);
  });
});
