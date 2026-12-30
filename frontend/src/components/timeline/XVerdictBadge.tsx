// The machine's read on a For You tweet (plan Phase 4), sitting on the card footer
// opposite the reader's own thumbs — "what it thinks" facing "what you think".
//
// Phase 4 badges and does not hide: an algorithm trained on a few hundred labels
// will be wrong, and a wrong verdict you cannot see is one you can never correct.
// So `neutral` renders nothing (it is the default answer, not a finding), only
// positive/negative appear, and the badge is a button into the detail pane where
// the neighbours that voted are listed.
import { Meh, Sparkles } from 'lucide-react';

import { t, type TextKey } from '@/lib/i18n';
import { cn } from '@/lib/utils';
import type { XVerdict, XVerdictMeta } from '@/lib/types';

interface Props {
  verdict: XVerdict | null;
  meta: XVerdictMeta | null;
  /** Opens the detail pane, where the evidence lives. */
  onOpen?: () => void;
  className?: string;
}

const STYLES: Record<'positive' | 'negative', { labelKey: TextKey; icon: typeof Sparkles; className: string }> = {
  positive: {
    labelKey: 'timeline:verdictBadge.recommended',
    icon: Sparkles,
    className: 'text-emerald-600 dark:text-emerald-400',
  },
  negative: {
    labelKey: 'timeline:verdictBadge.notForYou',
    icon: Meh,
    className: 'text-rose-500 dark:text-rose-400',
  },
};

/** "matches 3 tweets you marked 👎" — the one-line why, for the hover tooltip. */
function explain(meta: XVerdictMeta | null): string | undefined {
  const neighbors = meta?.neighbors;
  if (!neighbors?.length) return undefined;
  const downs = neighbors.filter((n) => n.label === 'down').length;
  const ups = neighbors.length - downs;
  const closest =
    ups > 0 && downs > 0
      ? t('timeline:verdictBadge.closestBoth', { ups, downs })
      : ups > 0
        ? t('timeline:verdictBadge.closestUps', { ups })
        : t('timeline:verdictBadge.closestDowns', { downs });
  if (typeof meta?.score !== 'number') return closest;
  return `${closest} · ${t('timeline:verdictBadge.score', { score: meta.score.toFixed(2) })}`;
}

export function XVerdictBadge({ verdict, meta, onOpen, className }: Props) {
  if (verdict !== 'positive' && verdict !== 'negative') return null;
  const { labelKey, icon: Icon, className: tone } = STYLES[verdict];
  const label = t(labelKey);

  return (
    <button
      type="button"
      onClick={onOpen}
      title={explain(meta)}
      aria-label={t('timeline:verdictBadge.label', { verdict: label })}
      className={cn(
        'inline-flex shrink-0 cursor-pointer items-center gap-1 rounded transition-colors hover:underline',
        tone,
        className,
      )}
    >
      <Icon className="size-3.5" />
      <span>{label}</span>
    </button>
  );
}
