export type Language = 'zh' | 'en';

/** UI languages a reader can get. While only one is open the UI is pinned to it, the
 *  system language is ignored and Settings hides 界面语言 and 摘要与转发语言. Adding 'en'
 *  opens English everywhere (`index.html` gets this list from `vite.config.ts`). */
export const OPEN_LANGUAGES: readonly Language[] = ['zh'];
