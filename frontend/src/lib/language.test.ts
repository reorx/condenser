import { afterEach, describe, expect, it, vi } from 'vitest';

import html from '../../index.html?raw';
import { LANGUAGE_STORAGE_KEY, LANGUAGE_TAGS, resolveLanguage, setLanguagePreference } from './language';
import type { Language } from './openLanguages';

const BOTH: Language[] = ['zh', 'en'];

afterEach(() => {
  localStorage.clear();
  vi.unstubAllGlobals();
});

describe('resolveLanguage', () => {
  it('is pinned while a single language is open, whatever is stored or preferred by the system', () => {
    expect(resolveLanguage('en', ['en-US'], ['zh'])).toBe('zh');
    expect(resolveLanguage('system', ['fr-FR'], ['zh'])).toBe('zh');
  });

  it('puts the stored choice before the system language', () => {
    expect(resolveLanguage('en', ['zh-CN'], BOTH)).toBe('en');
    expect(resolveLanguage('zh', ['en-US'], BOTH)).toBe('zh');
  });

  it('follows the first system language on offer, else English', () => {
    expect(resolveLanguage('system', ['fr-FR', 'zh-Hant-TW', 'en'], BOTH)).toBe('zh');
    expect(resolveLanguage(null, ['en-GB'], BOTH)).toBe('en');
    expect(resolveLanguage('system', ['ja-JP'], BOTH)).toBe('en');
    expect(resolveLanguage('klingon', [], BOTH)).toBe('en');
  });
});

describe('the inline copy in index.html', () => {
  const script = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].map((m) => m[1]).join('\n');

  it('sets the <html lang> that resolveLanguage would', () => {
    expect(script).toContain('__OPEN_LANGUAGES__');
    const systems = [[], ['zh-CN'], ['ZH-tw', 'en'], ['en-US', 'zh'], ['fr', 'en-GB'], ['ja-JP']];
    for (const open of [['zh'], ['en'], BOTH] as Language[][]) {
      for (const stored of [null, 'system', 'zh', 'en', 'klingon']) {
        for (const languages of systems) {
          localStorage.clear();
          if (stored) localStorage.setItem(LANGUAGE_STORAGE_KEY, stored);
          vi.stubGlobal('navigator', { languages });
          vi.stubGlobal('matchMedia', () => ({ matches: false }));
          document.documentElement.lang = '';
          new Function(script.replace('__OPEN_LANGUAGES__', JSON.stringify(open)))();
          expect(document.documentElement.lang, `${open} / ${stored} / ${languages}`).toBe(
            LANGUAGE_TAGS[resolveLanguage(stored, languages, open)],
          );
        }
      }
    }
  });
});

it('stores a new choice and reloads', () => {
  const reload = vi.fn();
  vi.stubGlobal('location', { reload });
  setLanguagePreference('en');
  expect(localStorage.getItem(LANGUAGE_STORAGE_KEY)).toBe('en');
  expect(reload).toHaveBeenCalledOnce();
});
