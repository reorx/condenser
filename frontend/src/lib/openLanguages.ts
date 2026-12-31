export type Language = 'zh' | 'en';

/** UI languages a reader can get. `index.html` gets this list from `vite.config.ts`.
 *  With a single entry the UI is pinned to it, the system language is ignored and
 *  Settings hides 界面语言 and 摘要与转发语言. */
export const OPEN_LANGUAGES: readonly Language[] = ['zh', 'en'];
