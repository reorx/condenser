import { useMutation, useQueryClient } from '@tanstack/react-query';
import { toast } from 'sonner';

import { api, errorMessage } from '@/lib/api';
import { t } from '@/lib/i18n';
import type { HnDisplayMode, HnFeedConfig, SourceGroup } from '@/lib/types';

/** Which stories reach the timeline. Three independent knobs on one config blob:
 *
 *  - `mode` — how many stories a day admits. Since schema v14 this is a *rate*,
 *    not a view filter: the server spreads it across the 24 hours and stamps each
 *    story as it is admitted, permanently. So widening admits more from here on
 *    and narrowing does not take back what a day already gave you — which is the
 *    whole point, since the old behaviour let a story vanish after it was read.
 *  - `minScore` — an absolute floor, aimed at the start of a UTC day when the
 *    quota's own population is still thin. A mature day cuts at 243-476 points,
 *    so it never binds there.
 *  - `maxPeakRank` — the best front-page position the story ever reached, aimed at
 *    the second-chance-pool repost. **Off by default**: measured on production it
 *    only ever caught stories the score floor had already taken, plus three of the
 *    archive's biggest hits, because peak_rank is the best rank we *sampled* and a
 *    story whose peak falls in a sampling gap is recorded on its way down.
 *
 *  Defaults mirror `condenser/sources/hn.py`, which is the authority — the two
 *  only meet on a subscription row that predates the floors, where the server
 *  fills them in and the menu must show the same thing.
 */
export type HnFeedRules = {
  mode: HnDisplayMode;
  minScore: number; // 0 = off
  maxPeakRank: number; // 0 = off
};

export const HN_DISPLAY_MODES: HnDisplayMode[] = ['top10', 'top20', 'half', 'all'];
export const HN_MIN_SCORES = [0, 30, 50, 100, 150];
export const HN_MAX_PEAK_RANKS = [0, 10, 20, 30];

const DEFAULTS: HnFeedRules = { mode: 'top20', minScore: 50, maxPeakRank: 0 };

function asMode(v: unknown): HnDisplayMode {
  return typeof v === 'string' && HN_DISPLAY_MODES.some((m) => m === v) ? (v as HnDisplayMode) : DEFAULTS.mode;
}

/** A stored floor, or its default. An absent key means "written before the floor
 *  existed" and must read as armed; only an explicit 0 turns one off. */
function asFloor(v: unknown, fallback: number): number {
  return typeof v === 'number' && Number.isInteger(v) && v >= 0 ? v : fallback;
}

export function hnFeedRules(config: HnFeedConfig | Record<string, unknown> | null | undefined): HnFeedRules {
  return {
    mode: asMode(config?.display_mode),
    minScore: asFloor(config?.min_score, DEFAULTS.minScore),
    maxPeakRank: asFloor(config?.max_peak_rank, DEFAULTS.maxPeakRank),
  };
}

/** The front feed's rules from the /api/sources cache. */
export function hnFeedRulesOf(sources: SourceGroup[] | undefined): HnFeedRules {
  const front = sources?.find((g) => g.source === 'hn')?.subscriptions.find((s) => s.channel_id === 'front');
  return hnFeedRules(front?.config);
}

export function hnModeLabel(mode: HnDisplayMode): string {
  return t(`subscriptions:hnRules.mode.${mode}`);
}

export function hnMinScoreLabel(score: number): string {
  return score === 0 ? t('subscriptions:hnRules.noMinimum') : t('subscriptions:hnRules.scoreAtLeast', { score });
}

export function hnPeakRankLabel(rank: number): string {
  return rank === 0 ? t('subscriptions:hnRules.anyRank') : t('subscriptions:hnRules.rankOrBetter', { rank });
}

/** One line naming all three rules — the trigger shows only the day quota, so
 *  this is where the floors stay visible without costing header width. It also
 *  says "from now on", because that is the one thing about these rules a reader
 *  can get wrong: they decide what is *let in*, not what is *shown*. */
export function hnRulesSummary(rules: HnFeedRules): string {
  const parts: string[] = [t(`subscriptions:hnRules.summary.mode.${rules.mode}`)];
  if (rules.minScore > 0) parts.push(t('subscriptions:hnRules.summary.minScore', { score: rules.minScore }));
  if (rules.maxPeakRank > 0) parts.push(t('subscriptions:hnRules.summary.maxPeakRank', { rank: rules.maxPeakRank }));
  return t('subscriptions:hnRules.summary.sentence', { rules: parts.join(' · ') });
}

/** PATCH one rule. The server merges into the stored config, so sending a single
 *  key is what keeps the other two. It also decides *future* admissions only, but
 *  the caches still have to refetch: what is already admitted is unaffected, and
 *  the reader should see that rather than guess. */
export function useSetHnFeedRules() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (patch: Partial<HnFeedConfig>) => api.hnSetConfig(patch),
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ['sources'] });
      qc.invalidateQueries({ queryKey: ['timeline'] });
      qc.invalidateQueries({ queryKey: ['timeline-days'] });
      qc.invalidateQueries({ queryKey: ['hn-status'] });
    },
    onError: (e) => toast.error(errorMessage(e, t('subscriptions:hnRules.saveFailed'))),
  });
}
