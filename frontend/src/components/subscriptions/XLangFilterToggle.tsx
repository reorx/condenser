import { useMutation, useQueryClient } from '@tanstack/react-query';
import { Languages } from 'lucide-react';
import { toast } from 'sonner';

import { Button } from '@/components/ui/button';
import { useAppMeta } from '@/hooks/useAppMeta';
import { api, errorMessage } from '@/lib/api';
import { languageLabel, listLabel } from '@/lib/format';
import { t } from '@/lib/i18n';
import { cn } from '@/lib/utils';

/** PATCH For You's `config.lang_filter` (the global language list lives in Settings). */
export function useSetXLangFilter(feed: string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (langFilter: boolean) => api.xSetConfig(feed, { lang_filter: langFilter }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ['x-subscriptions'] }),
    onError: (e) => toast.error(errorMessage(e, t('subscriptions:xLangFilter.saveFailed'))),
  });
}

/** For You's 「按全局语言过滤」 toggle, sitting beside `XAggregateMenu`.
 *
 *  The language list itself is a global preference (Settings → 推文过滤语言); this switch
 *  only says "For You obeys it". Filtering happens at ingest — a tweet outside the
 *  list is never archived — so flipping it changes future pushes, not history.
 *  With the switch on but no languages picked the filter is inert (fail-open),
 *  which is why that state gets a visible hint instead of silently doing nothing. */
export function XLangFilterToggle({ feed, enabled }: { feed: string; enabled: boolean }) {
  const meta = useAppMeta();
  const setFilter = useSetXLangFilter(feed);
  const languages = meta.data?.languages ?? [];
  const needsLanguages = enabled && languages.length === 0;
  const title = enabled
    ? needsLanguages
      ? t('subscriptions:xLangFilter.needsLanguagesTooltip')
      : t('subscriptions:xLangFilter.onTooltip', { languages: listLabel(languages.map(languageLabel)) })
    : t('subscriptions:xLangFilter.offTooltip');

  return (
    <Button
      variant="ghost"
      size="sm"
      className={cn(
        'h-8 gap-1 px-2 text-xs',
        enabled ? (needsLanguages ? 'text-amber-600 dark:text-amber-500' : 'text-foreground') : 'text-muted-foreground',
      )}
      disabled={setFilter.isPending}
      aria-pressed={enabled}
      title={title}
      onClick={() => setFilter.mutate(!enabled)}
    >
      <Languages className="size-3.5" />
      {enabled
        ? needsLanguages
          ? t('subscriptions:xLangFilter.needsLanguages')
          : t('subscriptions:xLangFilter.on')
        : t('subscriptions:xLangFilter.off')}
    </Button>
  );
}
