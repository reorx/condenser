import { useMutation, useQueryClient } from '@tanstack/react-query';
import { toast } from 'sonner';

import { api, errorMessage } from '@/lib/api';
import { t } from '@/lib/i18n';

/** Synchronously re-pull one channel's recent window, then surface fetched count + refresh views. */
export function useRefreshChannel() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (channelId: number) => api.tgRefreshChannel(channelId),
    onSuccess: (res) => {
      toast.success(res.new > 0 ? t('timeline:refresh.fetched', { count: res.new }) : t('timeline:refresh.upToDate'));
      qc.invalidateQueries({ queryKey: ['timeline'] });
      qc.invalidateQueries({ queryKey: ['timeline-days'] });
      qc.invalidateQueries({ queryKey: ['subscriptions'] });
      qc.invalidateQueries({ queryKey: ['sources'] });
    },
    onError: (e) => toast.error(errorMessage(e, t('timeline:refresh.failed'))),
  });
}

/** Page further back into one channel's history, then refresh the views that show it. */
export function useFetchOlder() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: ({ channelId, count }: { channelId: number; count?: number }) => api.tgFetchOlder(channelId, count),
    onSuccess: (res) => {
      toast.success(
        res.fetched > 0
          ? t('timeline:refresh.fetchedOlder', { count: res.fetched })
          : t('timeline:refresh.noOlder'),
      );
      qc.invalidateQueries({ queryKey: ['timeline'] });
      qc.invalidateQueries({ queryKey: ['timeline-days'] });
      qc.invalidateQueries({ queryKey: ['subscriptions'] });
      qc.invalidateQueries({ queryKey: ['sources'] });
    },
    onError: (e) => toast.error(errorMessage(e, t('timeline:refresh.olderFailed'))),
  });
}

/** Destructive: wipe one channel's cached messages + read state, then re-sync from scratch. */
export function useResetChannel() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (channelId: number) => api.tgResetChannel(channelId),
    onSuccess: (res) => {
      toast.success(t('timeline:refresh.resetDone', { count: res.fetched }));
      qc.invalidateQueries({ queryKey: ['timeline'] });
      qc.invalidateQueries({ queryKey: ['timeline-days'] });
      qc.invalidateQueries({ queryKey: ['subscriptions'] });
      qc.invalidateQueries({ queryKey: ['sources'] });
    },
    onError: (e) => toast.error(errorMessage(e, t('timeline:refresh.resetFailed'))),
  });
}

/** Kick off a background re-pull across all enabled channels; results surface via the new-content poll. */
export function useRefreshAll() {
  return useMutation({
    mutationFn: () => api.tgRefreshAll(),
    onSuccess: (res) => toast.success(t('timeline:refresh.allStarted', { count: res.channels })),
    onError: (e) => toast.error(errorMessage(e, t('timeline:refresh.allFailed'))),
  });
}
