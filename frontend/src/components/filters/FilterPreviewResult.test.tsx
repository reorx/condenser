import { describe, expect, it, vi } from 'vitest';
import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';

import { t } from '@/lib/i18n';
import { suggestionName } from '@/test/filterCopy';
import type { FilterPreviewResult as FilterPreviewResultData } from '@/lib/types';

import { FilterPreviewResult } from './FilterPreviewResult';

function result(over: Partial<FilterPreviewResultData> = {}): FilterPreviewResultData {
  return { scanned: 1000, matched: 0, samples: [], near_misses: null, ...over };
}

const NEAR_MISS = { count: 76, core: 'arc', example: 'archives', suggestion: 'arc*' };

function renderResult(data: FilterPreviewResultData, onUseSuggestion = vi.fn()) {
  render(
    <FilterPreviewResult
      scope="global"
      isPending={false}
      error={null}
      result={data}
      onUseSuggestion={onUseSuggestion}
    />,
  );
  return { onUseSuggestion };
}

describe('FilterPreviewResult', () => {
  it('shows the near-miss count, core keyword, example word and suggestion', () => {
    renderResult(result({ matched: 2, near_misses: NEAR_MISS }));
    expect(
      screen.getByText(
        t('filters:preview.nearMissMore', { count: 76, keyword: 'arc', example: 'archives' }),
      ),
    ).toBeInTheDocument();
    expect(screen.getByRole('button', { name: suggestionName('arc*') })).toBeInTheDocument();
  });

  it('hands the suggestion to onUseSuggestion when clicked', async () => {
    const { onUseSuggestion } = renderResult(result({ matched: 2, near_misses: NEAR_MISS }));
    await userEvent.setup().click(screen.getByRole('button', { name: suggestionName('arc*') }));
    expect(onUseSuggestion).toHaveBeenCalledWith('arc*');
  });

  it('still shows the near-miss line when nothing matches strictly', () => {
    renderResult(result({ near_misses: { count: 10, core: 'arc', example: 'research', suggestion: '*arc*' } }));
    expect(screen.getByText(t('filters:preview.noMatchGlobal', { count: 1000 }))).toBeInTheDocument();
    // "more" only makes sense on top of real matches.
    expect(screen.getByText(t('filters:preview.nearMiss', { count: 10, keyword: 'arc', example: 'research' }))).toBeInTheDocument();
    expect(screen.getByRole('button', { name: suggestionName('*arc*') })).toBeInTheDocument();
  });

  it('says "more" when there are matches too', () => {
    renderResult(result({ matched: 3, near_misses: { ...NEAR_MISS, count: 1 } }));
    expect(
      screen.getByText(
        t('filters:preview.nearMissMore', { count: 1, keyword: NEAR_MISS.core, example: NEAR_MISS.example }),
      ),
    ).toBeInTheDocument();
  });

  it('omits the near-miss line when the server returns null', () => {
    renderResult(result({ matched: 2 }));
    expect(screen.queryByRole('button')).not.toBeInTheDocument();
  });

  it('highlights each sample from its server ranges', () => {
    const { container } = render(
      <FilterPreviewResult
        scope="global"
        isPending={false}
        error={null}
        onUseSuggestion={vi.fn()}
        result={result({
          matched: 1,
          samples: [
            {
              channel_id: 1,
              message_id: 2,
              channel_title: 'Chan',
              date: '2026-10-25 08:00:00',
              text: '拥抱 AI 的 Arc 浏览器 archive',
              highlights: [[8, 11]],
            },
          ],
        })}
      />,
    );
    expect(Array.from(container.querySelectorAll('mark')).map((m) => m.textContent)).toEqual(['Arc']);
  });
});
