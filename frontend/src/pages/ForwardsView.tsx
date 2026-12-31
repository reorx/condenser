import { useMemo } from 'react';
import { Repeat2 } from 'lucide-react';

import { ForwardRecordRow } from '@/components/forwards/ForwardRecordRow';
import { IconBadge, PageHeader } from '@/components/PageHeader';
import { Spinner } from '@/components/Spinner';
import { useForwards } from '@/hooks/useForwards';
import { useInfiniteScrollSentinel } from '@/hooks/useInfiniteScrollSentinel';
import { t } from '@/lib/i18n';

/**
 * The forward log: which items I published into my own channel, and what I wrote
 * at the time.
 *
 * No channel filter, unlike Saved. This list is ordered by *record* — a row
 * belongs to one act of forwarding rather than to a channel — and its subject is
 * the comment.
 */
export function ForwardsView() {
  const query = useForwards();
  const entries = useMemo(() => query.data?.pages.flatMap((p) => p.items) ?? [], [query.data]);

  const sentinel = useInfiniteScrollSentinel(query);

  return (
    <>
      <PageHeader icon={<IconBadge icon={<Repeat2 className="size-5 text-sky-500" />} />} title={t('timeline:forwardLog.title')} />

      {query.isPending && (
        <div className="flex justify-center py-16">
          <Spinner className="size-5 text-muted-foreground" />
        </div>
      )}

      {query.isError && (
        <div className="flex flex-col items-center gap-3 px-6 py-16 text-center text-sm text-muted-foreground">
          <p>{t('timeline:forwardLog.loadFailed')}</p>
          <button className="underline" onClick={() => query.refetch()}>
            {t('retry')}
          </button>
        </div>
      )}

      {query.data && entries.length === 0 && (
        <div className="flex flex-col items-center gap-2 px-6 py-24 text-center text-balance text-muted-foreground">
          <Repeat2 className="size-8" />
          <p className="text-sm">{t('timeline:forwardLog.empty')}</p>
        </div>
      )}

      {entries.length > 0 && (
        <div>
          <div className="divide-y divide-border/50">
            {entries.map((entry) => (
              <ForwardRecordRow key={entry.record.id} entry={entry} />
            ))}
          </div>
          <div ref={sentinel} />
          {query.isFetchingNextPage && (
            <div className="flex justify-center py-6">
              <Spinner className="text-muted-foreground" />
            </div>
          )}
          {!query.hasNextPage && (
            <p className="py-8 text-center text-xs text-muted-foreground">{t('timeline:forwardLog.end')}</p>
          )}
        </div>
      )}
    </>
  );
}
