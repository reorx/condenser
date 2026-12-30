import { describe, expect, it } from 'vitest';

import { t } from './i18n';
import { subRowLabel, subTitleLabel } from './sources';
import type { SourceSub } from './types';

function sub(channel_id: string, name: string | null): SourceSub {
  return { channel_id, name, username: null, enabled: true, unread: 0 };
}

describe('the default HN subscription name', () => {
  it('is localized, in full where no source heading stands above it', () => {
    const front = sub('front', 'Hacker News Front Page');
    expect(subRowLabel('hn', front)).toBe(t('subscriptions:hn.frontPage'));
    expect(subTitleLabel('hn', front)).toBe(t('subscriptions:hn.frontPageFull'));
  });

  it('gives way to a name the reader chose', () => {
    expect(subRowLabel('hn', sub('front', 'My HN'))).toBe('My HN');
    expect(subTitleLabel('hn', sub('front', 'My HN'))).toBe('My HN');
  });

  it('means nothing special on another source', () => {
    expect(subTitleLabel('x', sub('a', 'Hacker News Front Page'))).toBe('Hacker News Front Page');
  });
});
