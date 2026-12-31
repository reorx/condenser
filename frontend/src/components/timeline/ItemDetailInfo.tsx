// The full-info block at the top of the item detail pane: a label/value list of
// everything known about the item (channel/author, timestamps, ranks, ids).
import { type ReactNode } from 'react';

import { ChannelAvatar } from '@/components/ChannelAvatar';
import { HnGlyph } from '@/components/HnGlyph';
import { RssGlyph } from '@/components/RssGlyph';
import { XAvatar } from '@/components/XAvatar';
import { channelName, compactNumber, fullDateLabel } from '@/lib/format';
import { t } from '@/lib/i18n';
import {
  feedbackReasonLabel,
  hnCommentsUrl,
  rssFeedLabel,
  sourceLabel,
  xFeedLabel,
  xProfileUrl,
  X_FORYOU_FEED,
} from '@/lib/sources';
import type { Subscription, TimelineItem } from '@/lib/types';
import { hnLinkAttrs } from '@/lib/vibeReader';

import { XVerdictDetail } from './XVerdictDetail';

function DetailRow({ label, children }: { label: string; children: ReactNode }) {
  return (
    <>
      <dt className="text-muted-foreground">{label}</dt>
      <dd className="min-w-0 break-words text-foreground/90">{children}</dd>
    </>
  );
}

/** Two columns, the first as wide as its longest label (English ones run past 64px). */
function DetailList({ children }: { children: ReactNode }) {
  return (
    <dl className="grid grid-cols-[minmax(4rem,max-content)_minmax(0,1fr)] gap-x-3 gap-y-1.5 text-sm">{children}</dl>
  );
}

interface Props {
  item: TimelineItem;
  /** The item's TG subscription row, when one is loaded (resolves the channel name). */
  sub?: Subscription | null;
}

/** Source-dispatched detail list for the open item. */
export function ItemDetailInfo({ item, sub }: Props) {
  const msg = item.telegram;
  const hn = item.hn;
  const tweet = item.x;
  const rss = item.rss;

  if (msg) {
    const fwd = msg.forward_info;
    const fwdName = fwd?.from_channel_name || fwd?.from_user_name || fwd?.post_author || null;
    const title = sub ? channelName(sub) : channelName(msg.channel);
    return (
      <DetailList>
        <DetailRow label={t('detail:label.channel')}>
          <span className="inline-flex items-center gap-1.5">
            <ChannelAvatar channelId={msg.channel_id} name={title} className="size-4 text-[8px]" />
            <span>{title}</span>
            {sub?.username && <span className="text-muted-foreground">@{sub.username}</span>}
          </span>
        </DetailRow>
        {msg.sender_name && <DetailRow label={t('detail:label.author')}>{msg.sender_name}</DetailRow>}
        <DetailRow label={t('detail:label.publishedAt')}>{fullDateLabel(msg.date)}</DetailRow>
        {msg.is_edited && msg.edit_date && <DetailRow label={t('detail:label.editedAt')}>{fullDateLabel(msg.edit_date)}</DetailRow>}
        {msg.is_forwarded && (
          <DetailRow label={t('detail:label.forwardedFrom')}>
            {fwdName ?? t('detail:value.unknownSource')}
            {fwd?.original_date && <span className="text-muted-foreground"> · {fullDateLabel(fwd.original_date)}</span>}
          </DetailRow>
        )}
        {msg.media_items.length > 0 && <DetailRow label={t('detail:label.media')}>{t('detail:value.mediaCount', { count: msg.media_items.length })}</DetailRow>}
        <DetailRow label={t('detail:label.itemId')}>{item.key}</DetailRow>
      </DetailList>
    );
  }

  if (tweet) {
    const m = tweet.metrics;
    return (
      <DetailList>
        <DetailRow label={t('detail:label.author')}>
          <span className="inline-flex items-center gap-1.5">
            <XAvatar handle={tweet.author_handle} name={tweet.author_name} className="size-4 text-[8px]" />
            <span>{tweet.author_name ?? t('detail:value.unknownAuthor')}</span>
            {tweet.author_handle && (
              <a
                href={xProfileUrl(tweet.author_handle)}
                target="_blank"
                rel="noreferrer"
                className="text-muted-foreground hover:underline"
              >
                @{tweet.author_handle}
              </a>
            )}
          </span>
        </DetailRow>
        <DetailRow label={t('detail:label.xSource')}>
          {tweet.feed === X_FORYOU_FEED ? t('detail:value.xForYouSource') : `X · ${xFeedLabel(tweet.feed)}`}
        </DetailRow>
        {tweet.created_at && <DetailRow label={t('detail:label.publishedAt')}>{fullDateLabel(tweet.created_at)}</DetailRow>}
        {/* For You sorts on this, so it is the position you actually see it at. */}
        <DetailRow label={t('detail:label.fetchedAt')}>{fullDateLabel(tweet.first_seen_at)}</DetailRow>
        {m && (
          <DetailRow label={t('detail:label.engagement')}>
            {[
              t('detail:value.xLikes', { count: m.like_count ?? 0, value: compactNumber(m.like_count) }),
              t('detail:value.xRetweets', { count: m.retweet_count ?? 0, value: compactNumber(m.retweet_count) }),
              t('detail:value.xReplies', { count: m.reply_count ?? 0, value: compactNumber(m.reply_count) }),
            ].join(' · ')}
          </DetailRow>
        )}
        {tweet.rt_of_handle && <DetailRow label={t('detail:label.retweetedFrom')}>@{tweet.rt_of_handle}</DetailRow>}
        {tweet.quote && (
          <DetailRow label={t('detail:label.quotedTweet')}>
            {tweet.quote.author_handle ? `@${tweet.quote.author_handle}` : t('detail:value.unknownAuthor')}
          </DetailRow>
        )}
        {tweet.reply_to_id && <DetailRow label={t('detail:label.reply')}>{t('detail:value.isReply')}</DetailRow>}
        {tweet.media && tweet.media.length > 0 && <DetailRow label={t('detail:label.media')}>{t('detail:value.mediaCount', { count: tweet.media.length })}</DetailRow>}
        {/* The reader's own label (Phase 3) — shown as a fact here; the card owns the
            buttons. The reason chip rides along, since the card shows it nowhere: this
            is where you check what a past self actually meant by that thumbs-down. */}
        {item.feedback && (
          <DetailRow label={t('detail:label.feedback')}>
            {item.feedback === 'up' ? t('detail:value.feedbackMore') : t('detail:value.feedbackLess')}
            {item.feedback_reason && ` · ${feedbackReasonLabel(item.feedback_reason)}`}
          </DetailRow>
        )}
        {tweet.verdict && (
          <DetailRow label={t('detail:label.verdict')}>
            <XVerdictDetail verdict={tweet.verdict} meta={tweet.verdict_meta} />
          </DetailRow>
        )}
        <DetailRow label={t('detail:label.itemId')}>{item.key}</DetailRow>
      </DetailList>
    );
  }

  if (rss) {
    return (
      <DetailList>
        <DetailRow label={t('detail:label.feed')}>
          <span className="inline-flex min-w-0 items-center gap-1.5">
            <RssGlyph className="size-4" />
            <span className="truncate">{rssFeedLabel(rss.feed_url, rss.feed_title)}</span>
          </span>
        </DetailRow>
        {rss.author && <DetailRow label={t('detail:label.author')}>{rss.author}</DetailRow>}
        {rss.published_at && <DetailRow label={t('detail:label.publishedAt')}>{fullDateLabel(rss.published_at)}</DetailRow>}
        {/* 抓取时间 is also the sort position whenever the feed declared none or
            declared one we did not believe — so when the two differ, say which is which. */}
        <DetailRow label={t('detail:label.fetchedAt')}>{fullDateLabel(rss.first_seen_at)}</DetailRow>
        {rss.published_at && rss.published_at !== item.datetime && (
          <DetailRow label={t('detail:label.sortedAt')}>
            {fullDateLabel(item.datetime)}
            <span className="text-muted-foreground"> · {t('detail:value.untrustedTime')}</span>
          </DetailRow>
        )}
        <DetailRow label={t('detail:label.feedUrl')}>
          <span className="break-all text-muted-foreground">{rss.feed_url}</span>
        </DetailRow>
        <DetailRow label={t('detail:label.itemId')}>{item.key}</DetailRow>
      </DetailList>
    );
  }

  if (!hn) return null;
  return (
    <DetailList>
      <DetailRow label={t('detail:label.source')}>
        <span className="inline-flex items-center gap-1.5">
          <HnGlyph className="size-4 text-[8px]" />
          <span>{sourceLabel('hn')}</span>
          {hn.type === 'job' && <span className="text-muted-foreground">{t('detail:value.job')}</span>}
        </span>
      </DetailRow>
      {hn.author && <DetailRow label={t('detail:label.author')}>{hn.author}</DetailRow>}
      {hn.submitted_at && <DetailRow label={t('detail:label.submittedAt')}>{fullDateLabel(hn.submitted_at)}</DetailRow>}
      <DetailRow label={t('detail:label.frontPageAt')}>{fullDateLabel(hn.first_seen_at)}</DetailRow>
      {/* 上榜 ≠ 入选：前者是它出现在 HN 首页的时刻，后者是它够格进入时间线的时刻，
          也是它在时间线上的位置。两者之间的间隔就是它挣到这个位置花的时间。 */}
      {hn.qualified_at && <DetailRow label={t('detail:label.includedAt')}>{fullDateLabel(hn.qualified_at)}</DetailRow>}
      <DetailRow label={t('detail:label.popularity')}>
        {t('detail:value.hnPoints', { count: hn.score })}
        {' · '}
        <a
          href={hnCommentsUrl(hn.id)}
          target="_blank"
          rel="noreferrer"
          {...hnLinkAttrs(hn)}
          className="hover:underline"
        >
          {t('detail:value.hnComments', { count: hn.comments_count })}
        </a>
      </DetailRow>
      {(hn.day_rank != null || hn.peak_rank != null) && (
        <DetailRow label={t('detail:label.rank')}>
          {hn.day_rank != null && <span>{t('detail:value.dailyRank', { rank: hn.day_rank })}</span>}
          {hn.day_rank != null && hn.peak_rank != null && <span aria-hidden> · </span>}
          {hn.peak_rank != null && <span>{t('detail:value.peakRank', { rank: hn.peak_rank })}</span>}
        </DetailRow>
      )}
      {hn.domain && <DetailRow label={t('detail:label.domain')}>{hn.domain}</DetailRow>}
      <DetailRow label={t('detail:label.itemId')}>{item.key}</DetailRow>
    </DetailList>
  );
}
