import { extractUrls } from './extractUrls';
import { t, type TextKey } from './i18n';
import { stripTrailingMediaTco, urlEntityMap } from './xUrls';
import type { ItemFeedbackReason, Source, SourceSub, XTweet } from './types';

const LABELS: Record<Source, string> = {
  telegram: 'Telegram',
  hn: 'Hacker News',
  x: 'X',
  rss: 'RSS',
};

/** The down-reason chips, in the order they are offered. Shared by the card that asks
 *  and the detail pane that reports the answer back, so the two can never drift. */
export const FEEDBACK_REASONS: { value: ItemFeedbackReason; labelKey: TextKey }[] = [
  { value: 'topic', labelKey: 'timeline:feedback.reason.topic' },
  { value: 'promo', labelKey: 'timeline:feedback.reason.promo' },
  { value: 'ai_slop', labelKey: 'timeline:feedback.reason.ai_slop' },
  // 钩子 + FOMO + 「save this 🔖」+ 正文钓在评论区。和「广告营销」分开：那个是卖东西，
  // 这个是钓互动，喂的通道也不同（话术是词汇级的，广告更接近意图）。标签取「博眼球」
  // 而不是直译，读者按的时候不用先在心里翻译一遍；值本身仍是那个超集。
  { value: 'engagement_farming', labelKey: 'timeline:feedback.reason.engagement_farming' },
  { value: 'author', labelKey: 'timeline:feedback.reason.author' },
];

export function feedbackReasonLabel(reason: ItemFeedbackReason): string {
  const known = FEEDBACK_REASONS.find((r) => r.value === reason);
  return known ? t(known.labelKey) : reason;
}

/** The X feed keys that are not account handles: the algorithmic For You timeline
 *  and the chronological "accounts you follow" one. */
export const X_FORYOU_FEED = 'foryou';
export const X_FOLLOWING_FEED = 'following';

/** Is this one of the two whole-timeline feeds rather than a single account? They
 *  have no avatar, no profile and (unlike an account you chose to subscribe to) a
 *  say in how much of them reaches the aggregate timeline. */
export function isXSyntheticFeed(feed: string): boolean {
  return feed === X_FORYOU_FEED || feed === X_FOLLOWING_FEED;
}

/** Display name for an X feed row (a followed account falls back to its handle). */
export function xFeedLabel(feed: string, name?: string | null): string {
  if (feed === X_FORYOU_FEED) return 'For You';
  if (feed === X_FOLLOWING_FEED) return 'Following';
  return name || `@${feed}`;
}

export function isSource(v: string | undefined | null): v is Source {
  return v === 'telegram' || v === 'hn' || v === 'x' || v === 'rss';
}

/** Display name for an RSS feed. The URL is the fallback because it *is* the key —
 *  the reader typed it, so it is at worst unfamiliar, never meaningless. The scheme
 *  and any trailing `/feed.xml` are dropped: with 100 rows in a sidebar, what
 *  distinguishes them is the host. */
export function rssFeedLabel(feedUrl: string, name?: string | null): string {
  if (name) return name;
  return feedUrl.replace(/^https?:\/\//, '').replace(/\/$/, '');
}

/** Display name for a source group (sidebar headers, /s/:source view titles). */
export function sourceLabel(source: Source): string {
  return LABELS[source];
}

/** The HN discussion page for a story (comments URLs are client-assembled). */
export function hnCommentsUrl(storyId: number): string {
  return `https://news.ycombinator.com/item?id=${storyId}`;
}

/** A tweet's permalink. X accepts any handle in the path, so an unknown author
 *  still resolves via the placeholder ('i' is X's own canonical stand-in). */
export function xTweetUrl(tweetId: string, handle?: string | null): string {
  return `https://x.com/${handle || 'i'}/status/${tweetId}`;
}

export function xProfileUrl(handle: string): string {
  return `https://x.com/${handle}`;
}

/** URLs from a tweet worth previewing. X appends a t.co link to the text for its own
 *  attachments (photos, video, the quoted tweet) — previewing that just renders the
 *  tweet we are already looking at, so the self-link is dropped.
 *
 *  With url entities (v13) each t.co previews as its expanded original — better
 *  metadata, and no t.co redirect to chase. A media self-link is recognized
 *  precisely (a trailing t.co the entities don't know), and the quote's own
 *  permalink by its expanded form carrying the quoted status id. Rows without
 *  entities keep the older trailing-self-link heuristic. */
export function xPreviewUrls(tweet: XTweet): string[] {
  const hasAttachment = (tweet.media?.length ?? 0) > 0 || !!tweet.quote;
  if (tweet.urls) {
    const entities = urlEntityMap(tweet.urls);
    const body = stripTrailingMediaTco(tweet.text ?? '', entities, (tweet.media?.length ?? 0) > 0);
    const out: string[] = [];
    for (const url of extractUrls(body)) {
      const expanded = entities.get(url)?.expanded_url ?? url;
      if (tweet.quote && expanded.includes(`/status/${tweet.quote.id}`)) continue;
      if (!out.includes(expanded)) out.push(expanded);
    }
    return out;
  }
  const urls = extractUrls(tweet.text);
  if (hasAttachment && urls.length > 0 && /^https?:\/\/t\.co\//i.test(urls[urls.length - 1])) {
    return urls.slice(0, -1);
  }
  return urls;
}

/** Display name for a /api/sources subscription row (`name` is already
 *  COALESCE(sub.name, source-side title) server-side). */
export function sourceSubLabel(sub: SourceSub): string {
  if (sub.name) return sub.name;
  if (sub.username) return `@${sub.username}`;
  return typeof sub.channel_id === 'number' ? t('channel.numbered', { id: sub.channel_id }) : String(sub.channel_id);
}

/** What the server names the HN subscription when it is created (`hn.py`). English and
 *  stored, so it is swapped for localized copy here; a name the reader chose is not. */
const HN_DEFAULT_NAME = 'Hacker News Front Page';

/** Display name for a subscription row under its source's heading (sidebar, search
 *  scope menu). RSS needs its own rule: its key is a full URL, so the generic
 *  fallback would print `https://…/feed.xml` where every other source prints a name. */
export function subRowLabel(source: Source, sub: SourceSub): string {
  if (source === 'hn' && sub.name === HN_DEFAULT_NAME) return t('subscriptions:hn.frontPage');
  if (source === 'rss') return rssFeedLabel(String(sub.channel_id), sub.name);
  return sourceSubLabel(sub);
}

/** The same subscription named on its own (a menu trigger, a page title), where
 *  "Front page" alone would not say whose. */
export function subTitleLabel(source: Source, sub: SourceSub): string {
  if (source === 'hn' && sub.name === HN_DEFAULT_NAME) return t('subscriptions:hn.frontPageFull');
  return subRowLabel(source, sub);
}
