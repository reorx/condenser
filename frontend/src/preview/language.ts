// The preview's own language switch. It ignores OPEN_LANGUAGES, so English copy can be
// looked at before English is offered to readers; `?lang=en` opens it directly.
import { i18next, uiLanguage } from '@/lib/i18n';

function requested(): string | null {
  return new URLSearchParams(window.location.search).get('lang');
}

export function applyPreviewLanguage() {
  const language = requested();
  if (language) void i18next.changeLanguage(language);
}

export function togglePreviewLanguage() {
  const url = new URL(window.location.href);
  url.searchParams.set('lang', uiLanguage() === 'zh' ? 'en' : 'zh');
  window.location.href = url.toString();
}
