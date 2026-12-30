"""Additive response fields and language selection across server surfaces."""

import random

import pytest
from fastapi.testclient import TestClient

from condenser import db, search
from condenser.app import create_app


@pytest.fixture
def client(env, monkeypatch):
    monkeypatch.setenv('CONDENSER_HN_ENABLED', 'false')
    monkeypatch.setenv('CONDENSER_X_ENABLED', 'true')
    monkeypatch.setenv('CONDENSER_RSS_ENABLED', 'true')
    with TestClient(create_app()) as c:
        assert c.post('/api/auth/login', json={'password': 'pw'}).status_code == 200
        yield c


@pytest.mark.parametrize(
    ('method', 'url', 'body', 'status', 'code', 'detail'),
    [
        ('GET', 'channels/1/avatar', None, 503, 'telegram_unauthorized', 'telegram not authorized'),
        ('GET', 'media/1/1', None, 503, 'telegram_unauthorized', 'telegram not authorized'),
        ('GET', 'tg/dialogs', None, 503, 'telegram_unauthorized', 'telegram not authorized'),
        ('POST', 'auth/login', {'password': 'no'}, 401, 'invalid_password', 'invalid password'),
        (
            'POST',
            'sources/hn/subscriptions',
            {'channel_id': 'front'},
            503,
            'source_disabled',
            'hn source is disabled by server config (CONDENSER_HN_ENABLED)',
        ),
        ('DELETE', 'sources/x/subscriptions/missing', None, 404, 'subscription_not_found', 'x subscription not found'),
        ('POST', 'filters', {'pattern': '*'}, 422, 'keyword_empty', 'Keyword is empty — * alone matches nothing'),
        ('GET', 'search?q=!!!', None, 422, 'query_empty', 'query contains nothing searchable'),
        (
            'GET',
            'search?q=hello',
            None,
            503,
            'search_unavailable',
            'search is unavailable: this SQLite build has no FTS5',
        ),
        (
            'POST',
            'sources/rss/subscriptions',
            {'url': 'oops'},
            422,
            'invalid_feed_url',
            "feed url must be an http(s) URL: 'oops'",
        ),
        ('POST', 'sources/x/subscriptions', {'channel_id': '??'}, 422, 'invalid_handle', "invalid x handle: '??'"),
        ('GET', 'x/tweets/123', None, 404, 'item_not_found', 'x tweet not found'),
        ('GET', 'rss/entries/123', None, 404, 'item_not_found', 'rss entry not found'),
        ('DELETE', 'auth/devices/42', None, 404, 'device_not_found', 'device not found'),
        ('DELETE', 'filters/42', None, 404, 'filter_not_found', 'filter not found'),
        ('DELETE', 'forwards/42', None, 404, 'forward_record_not_found', 'forward record not found'),
        (
            'PATCH',
            'annotations/tg:1:999/42',
            {'comment': 'updated'},
            404,
            'annotation_not_found',
            'annotation not found',
        ),
        ('GET', 'preview?url=mailto:editor@example.org', None, 400, 'invalid_preview_url', 'invalid url'),
        ('GET', 'preview/image?url=relative', None, 400, 'invalid_preview_url', 'invalid url'),
        ('PATCH', 'app/meta', {'backfill_days': 0}, 422, None, 'backfill_days must be positive'),
    ],
)
def test_api_error(client, monkeypatch, method, url, body, status, code, detail):
    monkeypatch.setattr(search, 'available', lambda: code != 'search_unavailable')
    response = client.request(method, '/api/' + url, json=body)
    assert response.status_code == status
    expected = {'detail': detail}
    if code:
        expected['code'] = code
    assert response.json() == expected


def test_content_language_independent_of_tweet_filter(client):
    url = '/api/app/meta'
    assert client.get(url).json()['content_language'] == 'zh'
    db.set_meta('content_language', 'fr')
    assert client.get(url).json()['content_language'] == 'zh'
    assert client.patch(url, json={'content_language': 'en'}).json()['content_language'] == 'en'
    assert client.patch(url, json={'languages': ['fr']}).json()['content_language'] == 'en'
    for bad in ('jp', '', None, 'en-US', 1):
        assert client.patch(url, json={'content_language': bad}).status_code == 422
    assert client.get(url).json()['content_language'] == 'en'
    assert client.patch(url, json={'content_language': 'zh'}).json()['languages'] == ['fr']


def test_released_languages_fallback_and_rendering(monkeypatch):
    from condenser import i18n

    monkeypatch.setitem(i18n.CATALOGS, 'zh', {'test_other': '共 {{count}} 条 {{name}}', 'missing': '中文'})
    monkeypatch.setitem(
        i18n.CATALOGS, 'en', {'test_one': '{{name}}: {{count}} item', 'test_other': '{{name}}: {{count}} items'}
    )
    monkeypatch.setattr(i18n, 'RELEASED', {'zh'})
    assert i18n.t('test', 'en', count=1, name='x') == '共 1 条 x'
    monkeypatch.setattr(i18n, 'RELEASED', {'zh', 'en'})
    assert i18n.t('missing', 'en') == '中文'
    rng = random.Random(123)
    for count in [1, 0, 2, *rng.sample(range(3, 1000), 30)]:
        name = ''.join(rng.choices('a<>\\&{}中文', k=10)) + '{{count}}'
        assert i18n.t('test', 'en', count=count, name=name) == f'{name}: {count} item' + ('' if count == 1 else 's')
        assert i18n.t('test', 'zh', count=count, name=name) == f'共 {count} 条 {name}'


def test_opml_parse_error_is_still_400(client):
    response = client.post('/api/sources/rss/opml', json={'opml': '<opml>'})
    assert response.status_code == 400
    assert response.json()['code'] == 'invalid_feed_url'
    assert response.json()['detail'].startswith('not valid OPML:')
