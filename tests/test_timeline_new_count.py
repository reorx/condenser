"""``GET /api/timeline/new/count`` — the count-only sibling of ``/timeline/new``
(plan 2026-09-07-ios-state-restore-new-content-pill.md §2).

The iOS "N 条新内容" pill only needs the number, so this endpoint runs each
source's ``fetch_new`` WHERE under a ``COUNT`` projection and never builds an
envelope. The contract pinned here: same number ``/timeline/new`` would report
(display units, not rows — an album is one), same ``unread_only`` mirroring, same
composite-cursor rules (a source without an anchor is skipped; garbage is 422).
"""

from fastapi.testclient import TestClient

from condenser import db, filters
from condenser.app import create_app
from tests.conftest import md, seed_channel, seed_messages
from tests.test_multi_source import _future_naive, keys_of, seed_hn, subscribe_hn


def _client():
    return TestClient(create_app())


def _login(client):
    assert client.post('/api/auth/login', json={'password': 'pw'}).status_code == 200


def _assert_new(client, head, expected, **params):
    """Small pages only: the full poll has a fetch cap, the count does not."""
    assert head
    params = {'after': head, **params}
    poll = client.get('/api/timeline/new', params=params)
    count = client.get('/api/timeline/new/count', params=params)
    assert poll.status_code == 200, poll.text
    assert count.status_code == 200, count.text
    assert keys_of(poll.json()['items']) == expected
    assert poll.json()['count'] == len(expected)
    assert count.json() == {'count': len(expected)}


def test_count_is_zero_at_head_and_grows_with_new_messages(env):
    with _client() as client:
        _login(client)
        seed_channel(1, 'C')
        seed_messages([md(1, 10, 1), md(1, 11, 2)])
        db.add_subscription(1)
        head = client.get('/api/timeline').json()['head_cursor']

        _assert_new(client, head, [])
        seed_messages([md(1, 12, 3)])
        filters.recompute_messages(1, [12])
        _assert_new(client, head, ['tg:1:12'])
        seed_messages([md(1, 13, 4)])
        filters.recompute_messages(1, [13])
        _assert_new(client, head, ['tg:1:13', 'tg:1:12'])


def test_telegram_counts_same_message_id_in_different_channels(env):
    with _client() as client:
        _login(client)
        for cid in (1, 2):
            seed_channel(cid, f'Channel {cid}')
            db.add_subscription(cid)
        seed_messages([md(1, 10, -1440)])
        head = client.get('/api/timeline').json()['head_cursor']

        seed_messages([md(1, 11, 1), md(2, 11, 2)])
        for cid in (1, 2):
            filters.recompute_messages(cid, [11])
        params = {'after': head}
        poll = client.get('/api/timeline/new', params=params).json()
        count = client.get('/api/timeline/new/count', params=params).json()
        day = client.get('/api/timeline/days').json()[0]
        assert keys_of(poll['items']) == ['tg:2:11', 'tg:1:11']
        assert (poll['count'], count['count'], day['count']) == (2, 2, 2)

        client.post('/api/read', json={'keys': ['tg:1:11']})
        _assert_new(client, head, ['tg:2:11'], unread_only=True)
        for cid in (1, 2):
            _assert_new(client, head, [f'tg:{cid}:11'], channel_id=cid)
            assert client.get('/api/timeline/days', params={'channel_id': cid}).json()[0]['count'] == 1


def test_count_telegram_album_is_one_unit(env):
    """Each channel's album is one card even if another album or message has its ID."""
    with _client() as client:
        _login(client)
        seed_channel(1, 'C')
        seed_messages([md(1, 10, 1)])
        db.add_subscription(1)
        seed_channel(2, 'D')
        db.add_subscription(2)
        head = client.get('/api/timeline').json()['head_cursor']

        for cid in (1, 2):
            seed_messages(
                [md(cid, 20 + i, 3 + cid, grouped_id=30, has_media=True, media_type='photo') for i in range(5)]
            )
            filters.recompute_messages(cid, list(range(20, 25)))
        seed_messages([md(1, 30, 6)])
        filters.recompute_messages(1, [30])
        _assert_new(client, head, ['tg:1:30', 'tg:2:20', 'tg:1:20'])
        assert keys_of(client.get('/api/timeline').json()['items']) == ['tg:1:30', 'tg:2:20', 'tg:1:20', 'tg:1:10']
        assert client.get('/api/timeline/days').json()[0]['count'] == 4
        subs = client.get('/api/subscriptions').json()
        assert {sub['channel_id']: sub['unread'] for sub in subs} == {1: 3, 2: 1}


def test_count_respects_unread_only(env):
    with _client() as client:
        _login(client)
        seed_channel(1, 'C')
        seed_messages([md(1, 10, 1), md(1, 11, 2), md(1, 12, 3)])
        db.add_subscription(1)
        client.post('/api/read', json={'keys': ['tg:1:12']})
        page = client.get('/api/timeline?unread_only=true').json()
        assert keys_of(page['items']) == ['tg:1:11', 'tg:1:10']
        head = page['head_cursor']

        # msg 12 is newer than the unread head but read → not new content
        _assert_new(client, head, [], unread_only='true')
        _assert_new(client, head, ['tg:1:12'])  # the all-items view does count it

        seed_messages([md(1, 13, 4)])
        filters.recompute_messages(1, [13])
        _assert_new(client, head, ['tg:1:13'], unread_only='true')


def test_count_sums_active_sources_and_honours_source_scope(env):
    with _client() as client:
        _login(client)
        seed_channel(1, 'C')
        seed_messages([md(1, 10, 1)])
        db.add_subscription(1)
        seed_channel(2, 'Other')
        db.add_subscription(2)
        subscribe_hn()
        seed_hn(100, 1)
        head = client.get('/api/timeline').json()['head_cursor']

        fs = _future_naive()
        for j in range(3):
            seed_hn(101 + j, 0, first_seen_at=fs, day=str(fs.date()))
        seed_messages([md(1, 11, 2), md(2, 12, 3)])
        filters.recompute_messages(1, [11])
        filters.recompute_messages(2, [12])

        hn = ['hn:103', 'hn:102', 'hn:101']
        telegram = ['tg:2:12', 'tg:1:11']
        _assert_new(client, head, hn + telegram)
        _assert_new(client, head, hn, source='hn')
        _assert_new(client, head, telegram, source='telegram')
        _assert_new(client, head, ['tg:1:11'], channel_id=1)


def test_count_skips_source_without_anchor(env):
    """A source subscribed after the page was loaded has no anchor → not counted
    until the client refetches page 1 (query_new's rule)."""
    with _client() as client:
        _login(client)
        seed_channel(1, 'C')
        seed_messages([md(1, 10, 1)])
        db.add_subscription(1)
        head = client.get('/api/timeline').json()['head_cursor']  # telegram only

        subscribe_hn()
        fs = _future_naive()
        seed_hn(101, 0, first_seen_at=fs, day=str(fs.date()))
        _assert_new(client, head, [])


def test_count_rejects_bad_cursor(env):
    with _client() as client:
        _login(client)
        assert client.get('/api/timeline/new/count', params={'after': 'garbage'}).status_code == 422


def test_count_requires_auth(env):
    with _client() as client:
        assert client.get('/api/timeline/new/count', params={'after': 'x'}).status_code == 401
