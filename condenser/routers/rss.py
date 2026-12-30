"""RSS source endpoints (plan 2026-08-20 §5).

Source-generic paths (``/api/sources/rss/...``), the HN/X router shape. One
deviation, forced by the source: an RSS subscription's key **is a URL**, which
cannot be a path segment (it carries its own slashes and query string), so
PATCH/DELETE identify the feed with a ``url`` query parameter instead of
``/subscriptions/{key}``. Everything else — subscribe-and-enable, pause, the
503 when the source is switched off, unsubscribe-keeps-the-archive — is the
same contract the other sources have.
"""

from fastapi import APIRouter, Depends, Query, Request

from .. import db, records
from ..auth import require_auth
from ..errors import api_error
from ..items import rss_envelope
from ..rss import RssManager, describe_subscription, normalize_feed_url, parse_opml
from ..sources import rss as rss_source
from ..types import RssOpmlBody, RssSubscribeBody, RssSubscriptionPatch

router = APIRouter(prefix='/api', tags=['rss'], dependencies=[Depends(require_auth)])

_URL_QUERY = Query(..., max_length=2000, description='the feed URL (this source keys on it)')


def get_rss(request: Request) -> RssManager:
    """Dependency: the process-wide RssManager from app state."""
    return request.app.state.rss


def _require_source_enabled(rss: RssManager) -> None:
    """With the master switch off the polling loop does not exist — accepting a
    subscribe/enable would archive nothing while reporting success (HN's B2)."""
    if not rss.settings.condenser_rss_enabled:
        raise api_error(503, 'source_disabled', 'rss source is disabled by server config (CONDENSER_RSS_ENABLED)')


def _normalize_or_422(url: str) -> str:
    try:
        return normalize_feed_url(url)
    except ValueError as e:
        raise api_error(422, 'invalid_feed_url', str(e))


@router.get('/sources/rss/subscriptions')
def list_rss_subscriptions(rss: RssManager = Depends(get_rss)):
    feeds = {f.url: f for f in db.list_rss_feeds()}
    threshold = rss.settings.condenser_rss_abnormal_failures
    return [describe_subscription(s, feeds.get(s.channel_id), threshold) for s in db.list_rss_subscriptions()]


@router.post('/sources/rss/subscriptions')
def add_rss_subscription(body: RssSubscribeBody, rss: RssManager = Depends(get_rss)):
    _require_source_enabled(rss)
    url = _normalize_or_422(body.url)
    sub, _ = db.add_rss_subscription(url, name=body.name)
    # fetch without waiting a full interval — also on re-subscribe (resume), which
    # is why the backoff is waived: the reader is asking for a try, now
    db.clear_rss_feed_backoff(url)
    rss.kick()
    return describe_subscription(sub)


@router.patch('/sources/rss/subscriptions')
def patch_rss_subscription(
    body: RssSubscriptionPatch,
    url: str = _URL_QUERY,
    rss: RssManager = Depends(get_rss),
):
    url = _normalize_or_422(url)
    sub = db.get_rss_subscription(url)
    if sub is None:
        raise api_error(404, 'subscription_not_found', 'rss subscription not found')
    if body.enabled:
        _require_source_enabled(rss)
    db.update_rss_subscription(url, enabled=body.enabled, config=body.config)
    if body.enabled:
        # resume = "try again": the wait is waived, the streak stays (it is evidence)
        db.clear_rss_feed_backoff(url)
        rss.kick()
    return describe_subscription(db.get_rss_subscription(url))


@router.post('/sources/rss/subscriptions/refresh')
async def refresh_rss_subscription(url: str = _URL_QUERY, rss: RssManager = Depends(get_rss)):
    """Fetch one feed right now and report how it went (Miniflux's per-feed Refresh).

    Deliberately ``async``: the fetch runs on the app loop like a round does, so
    the response can carry the feed's *new* state instead of a "queued" that
    leaves the row to be re-polled. Works on a paused feed too — checking whether
    a feed has come back is how the reader decides to resume it, and ignores the
    master switch for the same reason it ignores the pause: nothing is being
    subscribed, one request is being spent on the reader's explicit click.
    """
    url = _normalize_or_422(url)
    sub = db.get_rss_subscription(url)
    if sub is None:
        raise api_error(404, 'subscription_not_found', 'rss subscription not found')
    outcome = await rss.refresh_feed(sub)
    return {**outcome, 'subscription': describe_subscription(db.get_rss_subscription(url))}


@router.delete('/sources/rss/subscriptions')
def delete_rss_subscription(url: str = _URL_QUERY):
    url = _normalize_or_422(url)
    if db.get_rss_subscription(url) is None:
        raise api_error(404, 'subscription_not_found', 'rss subscription not found')
    # unsubscribe stops polling; archived entries are kept (TG/HN/X semantics)
    db.delete_rss_subscription(url)
    return {'ok': True}


@router.post('/sources/rss/opml')
def import_opml(body: RssOpmlBody, rss: RssManager = Depends(get_rss)):
    """Bulk-subscribe from an OPML export.

    Every feed goes through the same path a manual add does, so an import cannot
    produce a subscription a manual add could not. The three counts are the whole
    result: ``added`` is new subscriptions, ``skipped_existing`` feeds already
    subscribed (an import is expected to overlap what you have), and ``invalid``
    outlines whose ``xmlUrl`` is not an http(s) URL.
    """
    _require_source_enabled(rss)
    try:
        outlines = parse_opml(body.opml)
    except ValueError as e:
        raise api_error(400, 'invalid_feed_url', str(e))
    counts = {'added': 0, 'skipped_existing': 0, 'invalid': 0}
    for outline in outlines:
        try:
            url = normalize_feed_url(outline['url'])
        except ValueError:
            counts['invalid'] += 1
            continue
        # update_existing=False: an import must not reverse the reader's pause
        # decisions or relabel feeds — it only picks up what is new.
        _, created = db.add_rss_subscription(url, name=outline['title'], update_existing=False)
        counts['added' if created else 'skipped_existing'] += 1
    if counts['added']:
        rss.kick()
    return counts


@router.get('/rss/entries/{entry_id}')
def get_rss_entry(entry_id: int):
    """One entry as a full item envelope — **with** the article body.

    The other half of the 2026-08-23 split: the list carries a 500-character
    excerpt, and the body is fetched per entry, by whoever actually opens one.
    The shape is the ordinary envelope rather than a bespoke ``{content: ...}``
    so a client renders it with the card/detail code it already has.

    Not subscription-scoped — pausing a feed hides it from the reading list, it
    does not make an entry the reader saved or found in search unopenable. Falls
    back to the saved snapshot, which is where the article lives once retention
    (or an unsubscribe-and-purge) has taken the archive row.
    """
    row = rss_source.get_row(entry_id)
    if row is not None:
        envelope = rss_envelope(row, bool(row['is_read']), bool(row['is_saved']), with_content=True)
        return records.stamp_notes([envelope])[0]
    saved = records.rss_article(entry_id)
    if saved is None:
        raise api_error(404, 'item_not_found', 'rss entry not found')
    return saved


@router.get('/rss/status')
def rss_status(rss: RssManager = Depends(get_rss)):
    return rss.status()
