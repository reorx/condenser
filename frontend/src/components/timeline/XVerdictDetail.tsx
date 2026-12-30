// The "why" behind a For You verdict, in the item detail pane (plan Phase 4).
//
// The badge on the card is a claim; this is the evidence for it — which labeled
// tweets voted, how close each one was, and the score they produced. That trail
// is the whole reason Phase 4 badges instead of hiding: a verdict you can audit
// is one you can learn to trust (or catch being wrong and correct with a thumb).
import { t, type TextKey } from '@/lib/i18n';
import { xTweetUrl } from '@/lib/sources';
import type { XVerdict, XVerdictChannel, XVerdictMeta, XVerdictNeighbor } from '@/lib/types';

const VERDICT_LABEL: Record<XVerdict, TextKey> = {
  positive: 'detail:verdict.overall.positive',
  neutral: 'detail:verdict.overall.neutral',
  negative: 'detail:verdict.overall.negative',
};

// The channels in the reader's terms. Keyed by the backend's channel letters; an
// unknown key (a future channel) degrades to the letter rather than hiding the row.
const CHANNEL_LABEL: Record<string, TextKey> = {
  a: 'detail:verdict.signal.author',
  b: 'detail:verdict.signal.topic',
  c: 'detail:verdict.signal.attributes',
  d: 'detail:verdict.signal.words',
};

const VOTE_LABEL: Record<XVerdict, TextKey> = {
  positive: 'detail:verdict.vote.positive',
  neutral: 'detail:verdict.vote.neutral',
  negative: 'detail:verdict.vote.negative',
};

// The two ways the judge declines to commit, in the reader's terms.
const REASON_LABEL: Record<string, TextKey> = {
  out_of_domain: 'detail:verdict.reason.outOfDomain',
  no_text: 'detail:verdict.reason.noText',
};

// Channel C's flags, a closed taxonomy (`FLAG_GUIDE` in attributes.py). A flag added
// there first shows as its code until it is named here.
const ATTRIBUTE_LABEL: Record<string, TextKey> = {
  promo_cta: 'detail:verdict.attribute.promo_cta',
  engagement_bait: 'detail:verdict.attribute.engagement_bait',
  thread_bait: 'detail:verdict.attribute.thread_bait',
  ai_slop: 'detail:verdict.attribute.ai_slop',
  listicle: 'detail:verdict.attribute.listicle',
  emoji_spam: 'detail:verdict.attribute.emoji_spam',
  humblebrag: 'detail:verdict.attribute.humblebrag',
  outrage: 'detail:verdict.attribute.outrage',
  poll_bait: 'detail:verdict.attribute.poll_bait',
  giveaway: 'detail:verdict.attribute.giveaway',
  crypto_shill: 'detail:verdict.attribute.crypto_shill',
  dropshipping: 'detail:verdict.attribute.dropshipping',
};

const LABEL_MARK: Record<XVerdictNeighbor['label'], string> = {
  up: '👍',
  down: '👎',
  save: '🔖',
};

function NeighborRow({ neighbor }: { neighbor: XVerdictNeighbor }) {
  return (
    <li className="flex items-center gap-2">
      <span aria-hidden>{LABEL_MARK[neighbor.label]}</span>
      <a
        href={xTweetUrl(neighbor.tweet_id, neighbor.handle)}
        target="_blank"
        rel="noreferrer"
        className="truncate hover:underline"
        title={t('detail:verdict.neighborTooltip', { id: neighbor.tweet_id, distance: neighbor.distance })}
      >
        {neighbor.handle ? `@${neighbor.handle}` : neighbor.tweet_id}
      </a>
      <span className="ml-auto shrink-0 text-muted-foreground tabular-nums">{neighbor.distance.toFixed(2)}</span>
    </li>
  );
}

function attributeLabel(flag: string): string {
  const key = ATTRIBUTE_LABEL[flag];
  return key ? t(key) : flag;
}

function evidenceLine(channel: XVerdictChannel): string | null {
  // Channel D names words, channel C names attributes, channel A names the account
  // and your record with it; channel B's neighbours are rendered above from the
  // meta's top level, so its row is just the vote.
  if (channel.handle) {
    return t('detail:verdict.authorHistory', {
      handle: channel.handle,
      less: channel.down ?? 0,
      more: channel.up ?? 0,
    });
  }
  // Tokens are quoted from the tweets, so only the attributes are translated.
  const pairs = channel.tokens ?? channel.flags?.map(([flag, weight]) => [attributeLabel(flag), weight] as const) ?? [];
  if (pairs.length === 0) return null;
  return pairs.map(([name, weight]) => `${name} ${weight > 0 ? '+' : ''}${weight.toFixed(2)}`).join(' · ');
}

function ChannelRow({ channelKey, channel }: { channelKey: string; channel: XVerdictChannel }) {
  const evidence = evidenceLine(channel);
  const signalKey = CHANNEL_LABEL[channelKey];
  return (
    <li>
      <div className="flex items-center gap-2">
        <span>{signalKey ? t(signalKey) : channelKey}</span>
        {channel.verdict && (
          <span className={channel.verdict === 'negative' ? 'text-destructive' : 'text-muted-foreground'}>
            {t(VOTE_LABEL[channel.verdict])}
          </span>
        )}
        {channel.shadow && <span className="text-muted-foreground">{t('detail:verdict.observing')}</span>}
        <span className="ml-auto shrink-0 text-muted-foreground tabular-nums">{channel.score.toFixed(2)}</span>
      </div>
      {evidence && <div className="truncate text-xs text-muted-foreground">{evidence}</div>}
    </li>
  );
}

interface Props {
  verdict: XVerdict;
  meta: XVerdictMeta | null;
}

export function XVerdictDetail({ verdict, meta }: Props) {
  const neighbors = meta?.neighbors ?? [];
  const reasonKey = meta?.reason ? REASON_LABEL[meta.reason] : null;
  const channels = Object.entries(meta?.channels ?? {});

  return (
    <div className="space-y-1">
      <div>
        {t(VERDICT_LABEL[verdict])}
        {typeof meta?.score === 'number' && (
          <span className="ml-1.5 text-muted-foreground tabular-nums">
            {t('detail:verdict.score', { score: meta.score.toFixed(2) })}
          </span>
        )}
      </div>
      {reasonKey && <div className="text-muted-foreground">{t(reasonKey)}</div>}
      {neighbors.length > 0 && (
        <>
          <div className="text-muted-foreground">{t('detail:verdict.neighborsTitle')}</div>
          <ul className="space-y-0.5">
            {neighbors.map((neighbor) => (
              <NeighborRow key={neighbor.tweet_id} neighbor={neighbor} />
            ))}
          </ul>
        </>
      )}
      {channels.length > 0 && (
        <>
          <div className="text-muted-foreground">{t('detail:verdict.signalsTitle')}</div>
          <ul className="space-y-0.5">
            {channels.map(([key, channel]) => (
              <ChannelRow key={key} channelKey={key} channel={channel} />
            ))}
          </ul>
        </>
      )}
      {meta?.model && (
        <div className="text-xs text-muted-foreground">
          {meta.model}
          {meta.algo ? ` / ${meta.algo}` : ''}
        </div>
      )}
    </div>
  );
}
