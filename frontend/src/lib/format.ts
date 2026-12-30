import { format, formatDistanceStrict, isToday, isYesterday, parseISO } from 'date-fns';
import { enUS, zhCN } from 'date-fns/locale';

import { i18next, t, uiLanguage, uiLanguageTag } from './i18n';
import type { ChannelRef, Subscription } from './types';

/**
 * Backend datetimes are naive ISO strings that are actually UTC (Telegram is UTC,
 * stored without tz). Append 'Z' so they render correctly in the user's locale.
 */
export function parseDate(s: string | null | undefined): Date | null {
  if (!s) return null;
  const hasTz = /[zZ]$/.test(s) || /[+-]\d\d:?\d\d$/.test(s);
  return parseISO(hasTz ? s : `${s}Z`);
}

function dateLocale() {
  return uiLanguage() === 'en' ? enUS : zhCN;
}

/** A tweet language code by name; one without copy stays a code. */
export function languageLabel(code: string): string {
  return i18next.exists(`languageName.${code}`) ? t(`languageName.${code}` as 'languageName.zh') : code;
}

/** "中文、English和日语" / "Chinese, English, and Japanese". */
export function listLabel(items: string[]): string {
  return new Intl.ListFormat(uiLanguageTag(), { type: 'conjunction' }).format(items);
}

export function timeLabel(s: string): string {
  const d = parseDate(s);
  return d ? format(d, 'HH:mm') : '';
}

export function dayLabel(s: string): string {
  const d = parseDate(s);
  if (!d) return '';
  if (isToday(d)) return t('today');
  if (isYesterday(d)) return t('yesterday');
  return format(d, t('dateFormat.day'), { locale: dateLocale() });
}

export function fullDateLabel(s: string): string {
  const d = parseDate(s);
  return d ? format(d, t('dateFormat.full'), { locale: dateLocale() }) : '';
}

/** "2 hours ago" / "in 3 days" — a backend datetime relative to `now` (injectable
 *  for tests). Strict: no "about", no "almost" — a poll schedule reads better exact. */
export function relativeLabel(s: string, now: Date = new Date()): string {
  const d = parseDate(s);
  return d ? formatDistanceStrict(d, now, { addSuffix: true, locale: dateLocale() }) : '';
}

/** ISO day key (YYYY-MM-DD) in UTC, matching the backend's substr(date,1,10). */
export function dayKey(s: string): string {
  return s.slice(0, 10);
}

/** YYYY-MM-DD from a Date's calendar fields (used to align day-picker cells to backend day keys). */
export function toDayKey(d: Date): string {
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, '0');
  const day = String(d.getDate()).padStart(2, '0');
  return `${y}-${m}-${day}`;
}

/** Parse a YYYY-MM-DD day key into a local Date at midnight (inverse of toDayKey). */
export function fromDayKey(key: string): Date {
  const [y, m, d] = key.split('-').map(Number);
  return new Date(y, m - 1, d);
}

/** Compact label for a day key, e.g. "Jun 1". */
export function dayKeyLabel(key: string): string {
  return format(fromDayKey(key), t('dateFormat.monthDay'), { locale: dateLocale() });
}

/** Original t.me link for a message: public channels via @username, private via the /c/ form. */
export function tgMessageUrl(channelId: number, messageId: number, username?: string | null): string {
  return username ? `https://t.me/${username}/${messageId}` : `https://t.me/c/${channelId}/${messageId}`;
}

/** Short count for a chip: "1.2万" / "12K". */
export function compactNumber(n: number | null | undefined): string {
  if (n == null) return '';
  return new Intl.NumberFormat(uiLanguageTag(), { notation: 'compact' }).format(n);
}

/** Every digit, grouped the way the UI language does it. */
export function fullNumber(n: number): string {
  return new Intl.NumberFormat(uiLanguageTag()).format(n);
}

export function channelName(c: Pick<Subscription, 'title' | 'username' | 'channel_id'>): string;
export function channelName(c: ChannelRef | null | undefined): string;
export function channelName(
  c: Pick<Subscription, 'title' | 'username' | 'channel_id'> | ChannelRef | null | undefined,
): string {
  if (!c) return t('channel.unknown');
  if (c.title) return c.title;
  if (c.username) return `@${c.username}`;
  const id = 'channel_id' in c ? c.channel_id : c.id;
  return t('channel.numbered', { id });
}
