// A Hacker News story card: title as the main act (external link, or the comments
// page for self-posts), the AI summary under it when the server wrote one (marked
// as machine words — `AiSummaryBlock`), score/comments/domain/day-rank meta, sanitized
// self-post text behind a clamp toggle, muted job posts, and the shared
// details-pane entry on the submitted time.
import { memo, useCallback, useMemo, useState } from 'react';
import { Bookmark } from 'lucide-react';

import { HnGlyph } from '@/components/HnGlyph';
import { useSaveToggle } from '@/hooks/useSaveToggle';
import { fullDateLabel, timeLabel } from '@/lib/format';
import { t } from '@/lib/i18n';
import { useItemDetailPane } from '@/lib/itemDetailPane';
import { sanitizeHtml } from '@/lib/sanitize';
import { hnCommentsUrl, sourceLabel } from '@/lib/sources';
import { useUnreadIndicator } from '@/lib/unreadIndicator';
import { cn } from '@/lib/utils';
import { hnLinkAttrs } from '@/lib/vibeReader';
import type { ReadTarget, TimelineItem } from '@/lib/types';

import { AiSummaryBlock, displaySummary } from './AiSummaryBlock';
import { AnnotationBadge } from './AnnotationBadge';
import { ForwardedBadge } from './ForwardedBadge';
import { VibeReaderBadge } from './VibeReaderBadge';
import { LinkPreviewCard } from './LinkPreviewCard';

interface Props {
  /** Envelope with `hn` present. */
  item: TimelineItem;
  /** Attach for scroll-past-to-read; omit in the saved view. Returns a ref cleanup. */
  observe?: (el: Element | null, target: ReadTarget) => (() => void) | void;
  /** Keys judged read but awaiting server confirmation (green "syncing" state). */
  pendingKeys?: Set<string>;
}

/** Self-posts longer than this stay clamped behind a "more" toggle. */
const CLAMP_THRESHOLD = 400;

/** Sanitized self-post body with a deterministic clamp (no layout measuring). */
function HnSelfText({ text }: { text: string }) {
  const [expanded, setExpanded] = useState(false);
  const clampable = text.length > CLAMP_THRESHOLD;
  return (
    <div className="mt-1">
      <div
        className={cn(
          'text-sm leading-relaxed break-words text-foreground/90',
          '[&_a]:break-all [&_a]:underline [&_a]:underline-offset-2 [&_p]:mt-2 [&_p:first-child]:mt-0',
          '[&_pre]:mt-2 [&_pre]:overflow-x-auto [&_pre]:rounded [&_pre]:bg-muted/50 [&_pre]:p-2 [&_pre]:text-xs',
          clampable && !expanded && 'line-clamp-5',
        )}
        // eslint-disable-next-line react/no-danger
        dangerouslySetInnerHTML={{ __html: sanitizeHtml(text) }}
      />
      {clampable && (
        <button
          type="button"
          onClick={() => setExpanded((v) => !v)}
          className="mt-1 text-xs font-medium text-sky-600 hover:underline dark:text-sky-400"
        >
          {expanded ? t('timeline:card.showLess') : t('timeline:card.showMore')}
        </button>
      )}
    </div>
  );
}

function HnCardImpl({ item, observe, pendingKeys }: Props) {
  const hn = item.hn!;
  const save = useSaveToggle();
  const { mode } = useUnreadIndicator();
  const { open, openPane } = useItemDetailPane();

  const attach = useCallback(
    (el: HTMLElement | null) => {
      if (observe && el && !item.is_read) return observe(el, { key: item.key, channelId: null });
    },
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [observe, item.is_read, item.key],
  );

  const commentsUrl = hnCommentsUrl(hn.id);
  // Both links the reader can open from this card, for the Vibe Reader badge.
  const vrUrls = useMemo(() => (hn.url ? [hn.url, commentsUrl] : [commentsUrl]), [hn.url, commentsUrl]);
  // Both outbound links carry the story's identity for the Vibe Reader delegate
  // (`AppShell`) — the extension then reads the thread directly instead of
  // searching Algolia for it. Attributes only; the clicks are not handled here.
  const vrAttrs = hnLinkAttrs(hn);
  const isJob = hn.type === 'job';
  const isActive = open?.key === item.key;
  // Under a summary the preview's description says the same thing a second time
  // (the summary was written from the article the description opens), so the
  // preview keeps only its title / image / site line — and is dropped outright
  // when the description was all it had.
  const hasSummary = displaySummary(hn.summary) != null;
  const preview = hn.url && hn.preview ? (hasSummary ? { ...hn.preview, description: null } : hn.preview) : null;
  const showPreview = !!preview && !!(preview.title || preview.description || preview.image);
  // Three read states: pending (judged read, sync unconfirmed) > unread > read.
  const isPending = pendingKeys?.has(item.key) ?? false;
  const position = fullDateLabel(item.datetime);
  const timeTitle = hn.submitted_at
    ? t('timeline:card.hnTimeTooltip', { submitted: fullDateLabel(hn.submitted_at), position })
    : t('timeline:card.hnTimeTooltipNoSubmit', { position });

  return (
    <article
      ref={attach}
      data-read={item.is_read ? '' : undefined}
      className={cn(
        'group relative border-b px-4 py-3 transition-colors duration-500 sm:px-5',
        mode !== 'divider'
          ? 'border-border/50'
          : isPending
            ? 'border-emerald-500 dark:border-emerald-400'
            : !item.is_read
              ? 'border-sky-500 dark:border-sky-400'
              : 'border-border/50',
        isActive && 'bg-muted/40',
      )}
    >
      <header className="flex items-center gap-2 text-xs text-muted-foreground">
        <div className="relative flex items-center gap-2">
          {mode === 'dot' && (
            <span
              aria-hidden
              className={cn(
                'absolute top-1/2 right-full mr-1.5 size-2 -translate-y-1/2 rounded-full transition-colors duration-500',
                isPending ? 'bg-emerald-500 dark:bg-emerald-400' : !item.is_read && 'bg-sky-500 dark:bg-sky-400',
              )}
            />
          )}
          <HnGlyph />
          <span className="font-medium text-foreground/80">{sourceLabel('hn')}</span>
        </div>
        <span aria-hidden>·</span>
        {/* Details-pane entry, matching MessageCard: the visible time is the story's
            submission time (the sort position is its front-page debut — see title). */}
        <button
          type="button"
          onClick={() => openPane(item)}
          title={timeTitle}
          aria-label={t('timeline:card.openStoryDetails')}
          className="cursor-pointer rounded underline-offset-2 transition-colors hover:text-foreground hover:underline"
        >
          <time>{timeLabel(hn.submitted_at ?? item.datetime)}</time>
        </button>
        <ForwardedBadge item={item} />
        <AnnotationBadge item={item} />
        <VibeReaderBadge urls={vrUrls} />
        {isJob && (
          <span className="rounded bg-muted px-1.5 py-0.5 text-[10px] font-medium tracking-wide uppercase">
            {t('timeline:card.job')}
          </span>
        )}
        <button
          type="button"
          onClick={() => save.mutate({ key: item.key, saved: !item.is_saved })}
          aria-label={item.is_saved ? t('timeline:card.unsave') : t('timeline:card.save')}
          aria-pressed={item.is_saved}
          className={cn(
            'ml-auto rounded p-1 transition-colors hover:bg-accent hover:text-accent-foreground',
            item.is_saved ? 'text-amber-500' : 'text-muted-foreground',
          )}
        >
          <Bookmark className={cn('size-4', item.is_saved && 'fill-current')} />
        </button>
      </header>

      <a
        href={hn.url ?? commentsUrl}
        target="_blank"
        rel="noreferrer"
        {...vrAttrs}
        className={cn(
          'mt-1 block text-sm leading-relaxed font-medium break-words hover:underline',
          isJob && 'text-muted-foreground',
        )}
      >
        {hn.title}
      </a>

      {!hn.url && hn.text && <HnSelfText text={hn.text} />}

      {/* The LLM summary (schema v19): what the article says, then what the thread
          makes of it — the reader decides from here whether to open either. Under
          the title and above the meta line, in the shared `AiSummaryBlock`, so
          machine words look the same on every surface that carries them. */}
      <AiSummaryBlock summary={hn.summary} className="mt-1.5" />

      <div className={cn('mt-1 flex items-center gap-2 text-xs text-muted-foreground', isJob && 'opacity-70')}>
        {hn.day_rank != null && (
          <span
            title={t('timeline:card.dailyRankTooltip')}
            className="font-medium text-orange-600 dark:text-orange-400"
          >
            #{hn.day_rank}
          </span>
        )}
        {!isJob && (
          <>
            <span>{t('timeline:card.points', { count: hn.score })}</span>
            <span aria-hidden>·</span>
            <a href={commentsUrl} target="_blank" rel="noreferrer" {...vrAttrs} className="hover:underline">
              {t('timeline:card.comments', { count: hn.comments_count })}
            </a>
          </>
        )}
        {hn.domain && (
          <>
            {!isJob && <span aria-hidden>·</span>}
            <span className="truncate">{hn.domain}</span>
          </>
        )}
      </div>

      {showPreview && (
        <div className="mt-2">
          <LinkPreviewCard preview={preview} />
        </div>
      )}
    </article>
  );
}

export const HnCard = memo(HnCardImpl);
