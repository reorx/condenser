// Pure logic tests opt into Node. Keep DOM imports and hooks in jsdom only.
if (typeof window !== 'undefined') {
  await import('./setupDom');
}

// Expectations are written against Chinese, whatever OPEN_LANGUAGES or the machine say.
const { i18next } = await import('@/lib/i18n');
await i18next.changeLanguage('zh');
