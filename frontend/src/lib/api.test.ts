import { afterEach, describe, expect, it, vi } from 'vitest';

import { api, ApiError, errorMessage } from './api';
import { t } from './i18n';

const FALLBACK = 'fallback copy';

afterEach(() => vi.restoreAllMocks());

describe('errorMessage', () => {
  it('shows the copy for a known code, never the server detail', () => {
    expect(errorMessage(new ApiError(404, 'raw detail', 'item_not_found'), FALLBACK)).toBe(t('errors:item_not_found'));
  });

  it('falls back for an unknown code, no code, and anything that is not an ApiError', () => {
    expect(errorMessage(new ApiError(500, 'raw detail', 'brand_new_code'), FALLBACK)).toBe(FALLBACK);
    expect(errorMessage(new ApiError(500, 'raw detail'), FALLBACK)).toBe(FALLBACK);
    expect(errorMessage(new TypeError('Failed to fetch'), FALLBACK)).toBe(FALLBACK);
  });

  it('reads the code off a failed response and keeps the detail for the console', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {});
    vi.spyOn(globalThis, 'fetch').mockResolvedValue(
      Response.json({ detail: 'subscription not found: 42', code: 'subscription_not_found' }, { status: 404 }),
    );
    const error = await api.deleteSubscription(42).catch((e: unknown) => e);
    expect(errorMessage(error, FALLBACK)).toBe(t('errors:subscription_not_found'));
    expect(warn).toHaveBeenCalledWith(expect.stringContaining('subscription not found: 42'));
  });
});
