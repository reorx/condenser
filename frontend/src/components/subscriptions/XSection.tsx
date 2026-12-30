import { useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { Plus } from 'lucide-react';
import { toast } from 'sonner';

import { ConfirmDialog } from '@/components/ConfirmDialog';
import { Spinner } from '@/components/Spinner';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { api, errorMessage } from '@/lib/api';
import { fullDateLabel } from '@/lib/format';
import { t, Trans } from '@/lib/i18n';
import type { XStatus, XSubscription } from '@/lib/types';

import { XSubscriptionRow } from './XSubscriptionRow';

/** The X tab on the Subscriptions page: subscribe to For You / followed accounts,
 *  pause or drop a feed, and see whether the local probe is actually pushing.
 *
 *  X data can only be read from a logged-in browser session, so unlike TG/HN the
 *  server never fetches: it just tells the probe what these subscriptions are. */
export function XSection() {
  const qc = useQueryClient();
  const { data: status } = useQuery({ queryKey: ['x-status'], queryFn: api.xStatus, refetchInterval: 60_000 });
  const { data: subs, isPending } = useQuery({ queryKey: ['x-subscriptions'], queryFn: api.listXSubscriptions });
  const [handle, setHandle] = useState('');
  const [pendingDelete, setPendingDelete] = useState<XSubscription | null>(null);

  const invalidate = () => {
    qc.invalidateQueries({ queryKey: ['x-status'] });
    qc.invalidateQueries({ queryKey: ['x-subscriptions'] });
  };
  const subscribe = useMutation({
    mutationFn: api.xSubscribe,
    onSuccess: () => {
      setHandle('');
      toast.success(t('subscriptions:x.subscribed'));
      invalidate();
    },
    onError: (e) => toast.error(errorMessage(e, t('subscriptions:subscribeFailed'))),
  });
  const setEnabled = useMutation({
    mutationFn: ({ channelId, enabled }: { channelId: string; enabled: boolean }) =>
      api.xSetEnabled(channelId, enabled),
    onError: (e) => toast.error(errorMessage(e, t('subscriptions:updateFailed'))),
    onSettled: invalidate,
  });
  const unsubscribe = useMutation({
    mutationFn: api.xUnsubscribe,
    onSuccess: () => toast.success(t('subscriptions:x.unsubscribed')),
    onError: (e) => toast.error(errorMessage(e, t('subscriptions:unsubscribeFailed'))),
    onSettled: invalidate,
  });

  const has = (kind: XSubscription['kind']) => (subs ?? []).some((s) => s.kind === kind);
  const disabled = !status?.source_enabled;

  return (
    <section>
      <div className="space-y-3 border-b px-4 py-3 sm:px-5">
        <p className="text-xs text-muted-foreground">
          <Trans i18nKey="subscriptions:x.description" components={{ b: <span className="font-medium" /> }} />
        </p>
        {disabled && (
          <p className="text-xs text-destructive">{t('subscriptions:x.disabled')}</p>
        )}
        <div className="flex flex-wrap items-center gap-2">
          <Button
            variant="outline"
            size="sm"
            disabled={has('following') || disabled || subscribe.isPending}
            onClick={() => subscribe.mutate('following')}
          >
            <Plus className="size-4" />
            {t('subscriptions:x.addFollowing')}
          </Button>
          <Button
            variant="outline"
            size="sm"
            disabled={has('home') || disabled || subscribe.isPending}
            onClick={() => subscribe.mutate('foryou')}
          >
            <Plus className="size-4" />
            {t('subscriptions:x.addForYou')}
          </Button>
          <form
            className="flex items-center gap-2"
            onSubmit={(e) => {
              e.preventDefault();
              if (handle.trim()) subscribe.mutate(handle.trim());
            }}
          >
            <Input
              value={handle}
              onChange={(e) => setHandle(e.target.value)}
              placeholder={t('subscriptions:x.accountPlaceholder')}
              className="h-8 w-40"
              disabled={disabled}
              aria-label={t('subscriptions:x.accountLabel')}
            />
            <Button type="submit" variant="outline" size="sm" disabled={!handle.trim() || disabled}>
              {subscribe.isPending ? <Spinner className="size-4" /> : <Plus className="size-4" />}
              {t('subscriptions:x.addAccount')}
            </Button>
          </form>
        </div>
      </div>

      {isPending ? (
        <div className="flex justify-center py-8">
          <Spinner className="size-5 text-muted-foreground" />
        </div>
      ) : (subs ?? []).length === 0 ? (
        <p className="px-4 py-8 text-center text-sm text-muted-foreground sm:px-5">{t('subscriptions:x.empty')}</p>
      ) : (
        <div className="divide-y">
          {(subs ?? []).map((sub) => (
            <XSubscriptionRow
              key={sub.channel_id}
              sub={sub}
              push={status?.last_push_counts[sub.channel_id]}
              busy={setEnabled.isPending}
              onToggle={(enabled) => setEnabled.mutate({ channelId: sub.channel_id, enabled })}
              onDelete={() => setPendingDelete(sub)}
            />
          ))}
        </div>
      )}

      {status && <XStatusLine status={status} />}

      <ConfirmDialog
        open={pendingDelete !== null}
        onOpenChange={(open) => !open && setPendingDelete(null)}
        title={t('subscriptions:unsubscribeFeedTitle')}
        description={t('subscriptions:x.unsubscribeDescription')}
        destructive
        confirmLabel={t('subscriptions:unsubscribe')}
        pending={unsubscribe.isPending}
        onConfirm={() =>
          pendingDelete && unsubscribe.mutate(pendingDelete.channel_id, { onSuccess: () => setPendingDelete(null) })
        }
      />
    </section>
  );
}

/** Why the For You verdict is quiet. Two very different silences look identical on
 *  the timeline — "not configured" and "still waiting for you to label enough" —
 *  and only one of them is something you can act on. */
function XVerdictLine({ verdict }: { verdict: XStatus['verdict'] }) {
  if (!verdict?.enabled) return null;
  if (!verdict.embedding_configured) return <div>{t('subscriptions:xVerdict.noEmbedding')}</div>;
  if (!verdict.index_available) return <div>{t('subscriptions:xVerdict.noIndex')}</div>;
  if (!verdict.ready) {
    const need = { positive: verdict.needs_positive, negative: verdict.needs_negative };
    return (
      <div>
        {need.positive > 0 && need.negative > 0
          ? t('subscriptions:xVerdict.needsBoth', need)
          : need.positive > 0
            ? t('subscriptions:xVerdict.needsPositive', need)
            : t('subscriptions:xVerdict.needsNegative', need)}
      </div>
    );
  }
  const { positive, negative, neutral } = verdict.judged;
  const parts: string[] = [
    t('subscriptions:xVerdict.totals', {
      positiveSamples: verdict.positives,
      negativeSamples: verdict.negatives,
      positive,
      negative,
      neutral,
    }),
  ];
  if (!verdict.negative_enabled) parts.push(t('subscriptions:xVerdict.negativeOff'));
  return <div>{parts.join(' · ')}</div>;
}

/** Whether the probe is alive at all, plus the archive size — the two things that
 *  tell you a silent feed is the probe's fault and not the server's. */
function XStatusLine({ status }: { status: XStatus }) {
  const parts: string[] = [
    t('subscriptions:x.tweetsArchived', { count: status.tweets_total }),
    t('subscriptions:x.feedItems', { count: status.feed_items_total }),
    status.last_push_at
      ? t('subscriptions:x.lastPush', { when: fullDateLabel(status.last_push_at) })
      : t('subscriptions:x.noPushYet'),
  ];
  return (
    <div className="space-y-1 border-t px-4 py-3 text-xs text-muted-foreground sm:px-5">
      <div>
        {parts.join(' · ')}
        {status.parse_errors > 0 && (
          <span className="text-destructive">
            {' · '}
            {t('subscriptions:x.parseErrorsTotal', { count: status.parse_errors })}
          </span>
        )}
      </div>
      <XVerdictLine verdict={status.verdict} />
    </div>
  );
}
