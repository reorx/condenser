import { t } from '@/lib/i18n';

/** Accessible name of the button that adopts a near-miss suggestion. The copy holds the
 *  pattern as a `<suggestion/>` element, which `t` returns as written. */
export function suggestionName(pattern: string): string {
  return t('filters:preview.useSuggestion').replace('<suggestion/>', pattern);
}
