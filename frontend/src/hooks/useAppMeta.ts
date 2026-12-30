import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { toast } from 'sonner';

import { api, errorMessage } from '@/lib/api';
import { t } from '@/lib/i18n';
import type { Language } from '@/lib/openLanguages';

/** Runtime app settings (GET /api/app/meta): schema version, backfill window, forward channel. */
export function useAppMeta() {
  return useQuery({
    queryKey: ['app-meta'],
    queryFn: () => api.getAppMeta(),
    staleTime: 60_000,
  });
}

/** Save the forward target channel; '' clears it (reads back as null). */
export function useSetForwardChannel() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (forwardChannel: string) => api.patchAppMeta({ forward_channel: forwardChannel }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ['app-meta'] }),
    onError: (e) => toast.error(errorMessage(e, t('settings:forwardChannel.saveFailed'))),
  });
}

/** Save the language the server writes AI summaries and forward captions in. */
export function useSetContentLanguage() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (language: Language) => api.patchAppMeta({ content_language: language }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ['app-meta'] }),
    onError: (e) => toast.error(errorMessage(e, t('settings:contentLanguage.saveFailed'))),
  });
}

/** Save the global language whitelist; [] clears it (= filter nothing). */
export function useSetLanguages() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (languages: string[]) => api.patchAppMeta({ languages }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ['app-meta'] }),
    onError: (e) => toast.error(errorMessage(e, t('settings:tweetLanguage.saveFailed'))),
  });
}
