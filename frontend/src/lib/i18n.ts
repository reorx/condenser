// UI copy lookup. Copy lives in `src/locales/{zh,en}/<namespace>.json`, Chinese is the
// source (`src/i18next.d.ts` types the keys from it, so a wrong key fails `pnpm build`).
// Initialized synchronously on import, so `t` is ready before React renders and works in
// hooks and plain functions alike. A language switch reloads the page, so nothing here
// needs to be reactive; still, call `t` while rendering and keep *keys* in module-level
// tables, so the preview and tests can switch language in place.
import i18next, { type ParseKeys } from 'i18next';
import type { ReactElement } from 'react';
import { initReactI18next, Trans as BaseTrans } from 'react-i18next';

import enAuth from '@/locales/en/auth.json';
import enCommon from '@/locales/en/common.json';
import enDetail from '@/locales/en/detail.json';
import enErrors from '@/locales/en/errors.json';
import enFilters from '@/locales/en/filters.json';
import enSearch from '@/locales/en/search.json';
import enSettings from '@/locales/en/settings.json';
import enShell from '@/locales/en/shell.json';
import enSubscriptions from '@/locales/en/subscriptions.json';
import enTimeline from '@/locales/en/timeline.json';
import zhAuth from '@/locales/zh/auth.json';
import zhCommon from '@/locales/zh/common.json';
import zhDetail from '@/locales/zh/detail.json';
import zhErrors from '@/locales/zh/errors.json';
import zhFilters from '@/locales/zh/filters.json';
import zhSearch from '@/locales/zh/search.json';
import zhSettings from '@/locales/zh/settings.json';
import zhShell from '@/locales/zh/shell.json';
import zhSubscriptions from '@/locales/zh/subscriptions.json';
import zhTimeline from '@/locales/zh/timeline.json';

import { LANGUAGE_TAGS, readLanguagePreference, resolveLanguage } from './language';
import { type Language, OPEN_LANGUAGES } from './openLanguages';

export const zhResources = {
  auth: zhAuth,
  common: zhCommon,
  detail: zhDetail,
  errors: zhErrors,
  filters: zhFilters,
  search: zhSearch,
  settings: zhSettings,
  shell: zhShell,
  subscriptions: zhSubscriptions,
  timeline: zhTimeline,
};

const enResources = {
  auth: enAuth,
  common: enCommon,
  detail: enDetail,
  errors: enErrors,
  filters: enFilters,
  search: enSearch,
  settings: enSettings,
  shell: enShell,
  subscriptions: enSubscriptions,
  timeline: enTimeline,
};

type Namespace = keyof typeof zhResources;

/** Any `namespace:key`, for tables that store keys. */
export type TextKey = { [N in Namespace]: `${N}:${ParseKeys<N>}` }[Namespace];

i18next.on('languageChanged', () => {
  if (typeof document !== 'undefined') document.documentElement.lang = uiLanguageTag();
});

void i18next.use(initReactI18next).init({
  resources: { zh: zhResources, en: enResources },
  lng: resolveLanguage(readLanguagePreference(), typeof navigator === 'undefined' ? [] : navigator.languages, OPEN_LANGUAGES),
  // Copy missing in English shows the Chinese source rather than a raw key.
  fallbackLng: 'zh',
  ns: Object.keys(zhResources),
  defaultNS: 'common',
  initAsync: false,
  interpolation: { escapeValue: false }, // React escapes
});

export { i18next };
export const t = i18next.t;

interface TransProps {
  i18nKey: TextKey;
  /** Element per tag in the copy: `<handle/>` renders `components.handle`. Pass values
   *  the server or a user wrote inside the element, never as text to be parsed. */
  components?: Record<string, ReactElement>;
}

/** Copy with elements inside it, typed to take a full `namespace:key` like `t`. */
export const Trans = BaseTrans as unknown as (props: TransProps) => ReactElement;

export function uiLanguage(): Language {
  return i18next.language === 'en' ? 'en' : 'zh';
}

export function uiLanguageTag(): string {
  return LANGUAGE_TAGS[uiLanguage()];
}
