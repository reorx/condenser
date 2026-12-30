// Which language the UI speaks: the reader's per-device preference, else the first
// system language we offer, else English. `index.html` repeats `resolveLanguage`
// inline to set <html lang> before first paint; `language.test.ts` keeps them equal.
import type { Language } from './openLanguages';

export type LanguagePreference = Language | 'system';

export const LANGUAGE_STORAGE_KEY = 'condenser-language';

/** The tag for <html lang>, Intl and collation. */
export const LANGUAGE_TAGS: Record<Language, string> = { zh: 'zh-CN', en: 'en' };

export function resolveLanguage(
  preference: string | null,
  systemLanguages: readonly string[],
  open: readonly Language[],
): Language {
  if (open.length === 1) return open[0];
  const offered = (code: string | null): code is Language => open.some((l) => l === code);
  if (offered(preference)) return preference;
  return systemLanguages.map((tag) => tag.toLowerCase().split('-')[0]).find(offered) ?? 'en';
}

export function readLanguagePreference(): LanguagePreference {
  // Pure-logic tests run in Node, where there is nothing stored.
  const stored = typeof window === 'undefined' ? null : window.localStorage.getItem(LANGUAGE_STORAGE_KEY);
  return stored === 'zh' || stored === 'en' ? stored : 'system';
}

/** Store the choice and reload: a fresh page leaves no cached label or date in the old language. */
export function setLanguagePreference(preference: LanguagePreference): void {
  window.localStorage.setItem(LANGUAGE_STORAGE_KEY, preference);
  window.location.reload();
}
