import { defineConfig } from 'i18next-cli';

// Used by `pnpm i18n:lint` only: copy written into JSX, and `t` calls whose variables do
// not match the resource. Keys are maintained by hand, so `extract` is not run.
export default defineConfig({
  locales: ['zh', 'en'],
  extract: {
    input: ['src/**/*.{ts,tsx}'],
    ignore: ['src/**/*.test.{ts,tsx}', 'src/test/**', 'src/preview/**', 'src/locales/**'],
    output: 'src/locales/{{language}}/{{namespace}}.json',
    defaultNS: 'common',
    primaryLanguage: 'zh',
  },
  lint: { acceptedTags: 'all' },
});
