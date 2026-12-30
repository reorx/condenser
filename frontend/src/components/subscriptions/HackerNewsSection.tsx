import { useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { Plus, Trash2 } from 'lucide-react';
import { toast } from 'sonner';

import { ConfirmDialog } from '@/components/ConfirmDialog';
import { HnFeedRulesMenu } from '@/components/HnFeedRulesMenu';
import { HnGlyph } from '@/components/HnGlyph';
import { Spinner } from '@/components/Spinner';
import { Button } from '@/components/ui/button';
import { Switch } from '@/components/ui/switch';
import { hnFeedRules } from '@/hooks/useHnFeedRules';
import { api, errorMessage } from '@/lib/api';
import { fullDateLabel } from '@/lib/format';
import { t } from '@/lib/i18n';
import type { HnStatus } from '@/lib/types';

/** The Hacker News block on the Subscriptions page: Front Page subscribe/unsubscribe,
 * sampling pause switch, display-mode (top N) config, and sampling/backfill status. */
export function HackerNewsSection() {
  const qc = useQueryClient();
  const { data: status, isPending } = useQuery({
    queryKey: ['hn-status'],
    queryFn: api.hnStatus,
    // sampling/backfill progress keeps moving server-side; keep the numbers fresh
    refetchInterval: 60_000,
  });
  const invalidate = () => {
    qc.invalidateQueries({ queryKey: ['hn-status'] });
    // the sidebar + /s/hn view render from these
    qc.invalidateQueries({ queryKey: ['sources'] });
    qc.invalidateQueries({ queryKey: ['timeline'] });
  };
  const subscribe = useMutation({
    mutationFn: api.hnSubscribe,
    onSuccess: () => {
      toast.success(t('subscriptions:hn.subscribed'));
      invalidate();
    },
    onError: (e) => toast.error(errorMessage(e, t('subscriptions:subscribeFailed'))),
  });
  const setEnabled = useMutation({
    mutationFn: api.hnSetEnabled,
    onError: (e) => toast.error(errorMessage(e, t('subscriptions:updateFailed'))),
    onSettled: invalidate,
  });
  const unsubscribe = useMutation({
    mutationFn: api.hnUnsubscribe,
    onSuccess: () => toast.success(t('subscriptions:hn.unsubscribed')),
    onError: (e) => toast.error(errorMessage(e, t('subscriptions:unsubscribeFailed'))),
    onSettled: invalidate,
  });
  const [confirmOpen, setConfirmOpen] = useState(false);

  return (
    <section>
      <div className="flex items-start justify-between gap-3 px-4 py-3 sm:px-5">
        <div>
          <p className="text-xs text-muted-foreground">{t('subscriptions:hn.description')}</p>
          {status && !status.source_enabled && (
            <p className="mt-1 text-xs text-destructive">{t('subscriptions:hn.disabled')}</p>
          )}
        </div>
        {status && !status.subscribed && (
          <Button
            variant="outline"
            size="sm"
            className="shrink-0"
            disabled={subscribe.isPending || !status.source_enabled}
            onClick={() => subscribe.mutate()}
          >
            {subscribe.isPending ? <Spinner className="size-4" /> : <Plus className="size-4" />}
            {t('subscriptions:hn.add')}
          </Button>
        )}
      </div>

      {isPending ? (
        <div className="flex justify-center py-8">
          <Spinner className="size-5 text-muted-foreground" />
        </div>
      ) : status?.subscribed ? (
        <div className="flex flex-wrap items-center gap-x-3 gap-y-2 px-4 py-3 sm:flex-nowrap sm:px-5">
          <HnGlyph className="size-9 shrink-0 rounded-full text-base" />
          <div className="min-w-0 basis-[calc(100%-3rem)] sm:basis-auto">
            <div className="truncate text-sm font-medium">{t('subscriptions:hn.frontPage')}</div>
            <HnStatusLine status={status} />
          </div>
          <div className="ml-auto flex items-center gap-2">
            <HnFeedRulesMenu rules={hnFeedRules(status.config)} />
            <Switch
              checked={status.enabled}
              onCheckedChange={(enabled) => setEnabled.mutate(enabled)}
              aria-label={status.enabled ? t('subscriptions:hn.pause') : t('subscriptions:hn.resume')}
            />
            <Button
              variant="ghost"
              size="icon"
              className="size-8 text-muted-foreground hover:text-destructive"
              aria-label={t('subscriptions:hn.unsubscribe')}
              onClick={() => setConfirmOpen(true)}
            >
              <Trash2 className="size-4" />
            </Button>
          </div>
        </div>
      ) : null}

      <ConfirmDialog
        open={confirmOpen}
        onOpenChange={setConfirmOpen}
        title={t('subscriptions:hn.unsubscribeTitle')}
        description={t('subscriptions:hn.unsubscribeDescription')}
        destructive
        confirmLabel={t('subscriptions:unsubscribe')}
        pending={unsubscribe.isPending}
        onConfirm={() => unsubscribe.mutate(undefined, { onSuccess: () => setConfirmOpen(false) })}
      />
    </section>
  );
}

/** One-line sampling summary under the feed name (archive size, last poll, backfill/error state). */
function HnStatusLine({ status }: { status: HnStatus }) {
  const parts: string[] = [
    t('subscriptions:archived', { count: status.stories_total }),
    t('subscriptions:hn.today', { count: status.stories_today }),
  ];
  if (status.last_poll_at) parts.push(t('subscriptions:hn.lastFetched', { when: fullDateLabel(status.last_poll_at) }));
  if (status.backfill_pending_days.length > 0)
    parts.push(t('subscriptions:hn.backfillPending', { count: status.backfill_pending_days.length }));
  return (
    <div className="text-xs text-muted-foreground">
      {parts.join(' · ')}
      {/* The exception itself is for the server log; the next round retries on its own. */}
      {status.last_error && <span className="text-destructive"> · {t('subscriptions:hn.fetchFailed')}</span>}
    </div>
  );
}
