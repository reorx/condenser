import { Check, ChevronDown } from 'lucide-react';

import { Button } from '@/components/ui/button';
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuLabel,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from '@/components/ui/dropdown-menu';
import {
  HN_DISPLAY_MODES,
  HN_MAX_PEAK_RANKS,
  HN_MIN_SCORES,
  hnMinScoreLabel,
  hnModeLabel,
  hnPeakRankLabel,
  hnRulesSummary,
  useSetHnFeedRules,
  type HnFeedRules,
} from '@/hooks/useHnFeedRules';
import { t } from '@/lib/i18n';
import type { HnFeedConfig } from '@/lib/types';

/** Which HN stories are admitted to the timeline: the day quota plus the two
 *  floors that keep an unformed day from letting in anything with a pulse (see
 *  `useHnFeedRules`).
 *
 *  One trigger rather than three, because the header has to fit on a phone — and
 *  because the day quota is the knob you actually change while the floors are set
 *  once. The trigger keeps showing the quota; the tooltip names all three and says
 *  the rules apply going forward, which since v14 they literally do. */
export function HnFeedRulesMenu({ rules }: { rules: HnFeedRules }) {
  const setRules = useSetHnFeedRules();
  const patch = (key: keyof HnFeedConfig, value: unknown, current: unknown) =>
    value !== current && setRules.mutate({ [key]: value } as Partial<HnFeedConfig>);

  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <Button
          variant="ghost"
          size="sm"
          className="h-8 gap-1 px-2 text-xs text-muted-foreground"
          disabled={setRules.isPending}
          title={hnRulesSummary(rules)}
        >
          {hnModeLabel(rules.mode)}
          <ChevronDown className="size-3.5" />
        </Button>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="end">
        <DropdownMenuLabel className="text-xs text-muted-foreground">
          {t('subscriptions:hnRules.dailyLimit')}
        </DropdownMenuLabel>
        {HN_DISPLAY_MODES.map((mode) => (
          <RuleOption
            key={mode}
            label={hnModeLabel(mode)}
            selected={mode === rules.mode}
            onSelect={() => patch('display_mode', mode, rules.mode)}
          />
        ))}
        <DropdownMenuSeparator />
        <DropdownMenuLabel className="text-xs text-muted-foreground">
          {t('subscriptions:hnRules.minScore')}
        </DropdownMenuLabel>
        {HN_MIN_SCORES.map((score) => (
          <RuleOption
            key={score}
            label={hnMinScoreLabel(score)}
            selected={score === rules.minScore}
            onSelect={() => patch('min_score', score, rules.minScore)}
          />
        ))}
        <DropdownMenuSeparator />
        <DropdownMenuLabel className="text-xs text-muted-foreground">
          {t('subscriptions:hnRules.maxPeakRank')}
        </DropdownMenuLabel>
        {HN_MAX_PEAK_RANKS.map((rank) => (
          <RuleOption
            key={rank}
            label={hnPeakRankLabel(rank)}
            selected={rank === rules.maxPeakRank}
            onSelect={() => patch('max_peak_rank', rank, rules.maxPeakRank)}
          />
        ))}
      </DropdownMenuContent>
    </DropdownMenu>
  );
}

function RuleOption({ label, selected, onSelect }: { label: string; selected: boolean; onSelect: () => void }) {
  return (
    <DropdownMenuItem onSelect={onSelect}>
      <Check className={selected ? 'size-4' : 'size-4 opacity-0'} />
      {label}
    </DropdownMenuItem>
  );
}
