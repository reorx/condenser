import { timeLabel } from '@/lib/format';
import { t } from '@/lib/i18n';
import type { FilterPreviewSample as FilterPreviewSampleData } from '@/lib/types';

import { HighlightedText } from './HighlightedText';

/** One matched message in the create-filter preview list, with the server's hit ranges highlighted. */
export function FilterPreviewSample({ sample }: { sample: FilterPreviewSampleData }) {
  return (
    <li className="min-w-0 px-3 py-2 text-sm">
      <div className="mb-0.5 flex items-center gap-2 text-xs text-muted-foreground">
        <span className="truncate">{sample.channel_title ?? t('channel.unknown')}</span>
        <span>·</span>
        <span className="tabular-nums">{timeLabel(sample.date)}</span>
      </div>
      <HighlightedText text={sample.text} ranges={sample.highlights} />
    </li>
  );
}
