import { afterEach, describe, expect, it } from 'vitest';

import { compactNumber, dayKeyLabel, dayLabel, fullDateLabel, fullNumber, relativeLabel } from './format';
import { i18next } from './i18n';

afterEach(() => i18next.changeLanguage('zh'));

// Local time, so the labels do not depend on the machine's zone.
const local = (day: number) => new Date(2020, 0, day, 9, 5).toISOString();

describe('dates and numbers', () => {
  it('read as Chinese', () => {
    expect(dayLabel(local(2))).toBe('1月2日 周四');
    expect(dayLabel(new Date().toISOString())).toBe(i18next.t('today'));
    expect(fullDateLabel(local(2))).toBe('2020年1月2日 · 09:05');
    expect(dayKeyLabel('2020-06-01')).toBe('6月1日');
    expect(relativeLabel(local(2), new Date(2020, 0, 4, 9, 5))).toBe('2 天前');
    expect([compactNumber(999), compactNumber(12_345), fullNumber(12_345)]).toEqual(['999', '1.2万', '12,345']);
  });

  it('read as English', async () => {
    await i18next.changeLanguage('en');
    expect(dayLabel(local(2))).toBe('Thu, Jan 2');
    expect(fullDateLabel(local(2))).toBe('Jan 2, 2020 · 09:05');
    expect(dayKeyLabel('2020-06-01')).toBe('Jun 1');
    expect(relativeLabel(local(2), new Date(2020, 0, 4, 9, 5))).toBe('2 days ago');
    expect([compactNumber(1_234), compactNumber(12_345), fullNumber(12_345)]).toEqual(['1.2K', '12K', '12,345']);
  });
});
