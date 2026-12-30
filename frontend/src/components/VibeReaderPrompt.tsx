// "Vibe Reader detected — link up?" (plan 2026-09-02 §2.2). Renders nothing; it
// watches the bridge and raises one sonner toast the first time a bridge shows up
// with the link off. 开启 asks the extension (the switch lives there); 不再提示
// writes a localStorage flag, the only piece of link state condenser keeps.
import { useEffect, useRef } from 'react';
import { toast } from 'sonner';

import { useVibeReader } from '@/hooks/useVibeReader';
import { t } from '@/lib/i18n';

export const VIBE_READER_PROMPT_KEY = 'condenser-vibe-reader-prompt';

function isDismissed(): boolean {
  try {
    return localStorage.getItem(VIBE_READER_PROMPT_KEY) === 'dismissed';
  } catch {
    return false;
  }
}

function dismiss() {
  try {
    localStorage.setItem(VIBE_READER_PROMPT_KEY, 'dismissed');
  } catch {
    // Storage unavailable: the prompt just comes back next load.
  }
}

export function VibeReaderPrompt() {
  const { available, linked, setLink } = useVibeReader();
  // Once per page load: the sidepanel closing and reopening is not news.
  const prompted = useRef(false);

  useEffect(() => {
    if (!available || linked || prompted.current || isDismissed()) return;
    prompted.current = true;
    toast(t('shell:vibeReader.promptTitle'), {
      description: t('shell:vibeReader.promptDescription'),
      duration: 15_000,
      action: { label: t('shell:vibeReader.promptEnable'), onClick: () => setLink(true) },
      cancel: { label: t('shell:vibeReader.promptDismiss'), onClick: dismiss },
    });
  }, [available, linked, setLink]);

  return null;
}
