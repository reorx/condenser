"""Reader language is per request, including on a warm document cache."""

import pytest

from condenser import crypto, i18n, purifier, purifier_x
from tests.test_purifier import ARTICLE, _client, _device, _install, _login, _page
from tests.test_purifier_x import _fx, _load


@pytest.fixture(autouse=True)
def reader(env, monkeypatch):
    purifier.clear_cache()
    _install(monkeypatch, _page(ARTICLE.encode()))
    monkeypatch.setattr(i18n, 'RELEASED', {'zh', 'en'})
    monkeypatch.setitem(
        i18n.CATALOGS,
        'en',
        {
            'reader.mode.readable': 'Reader view',
            'reader.mode.proxy': 'Full page',
            'reader.original': 'Original <b>&',
            'reader.signIn': 'Sign in',
            'x.compactSmall': '{{value}}K',
            'x.compactLarge': '{{value}}M',
            'x.likes_one': '{{number}} like',
            'x.likes_other': '{{number}} likes',
        },
    )
    with _client() as client:
        yield client
    purifier.clear_cache()


def test_exchange_writes_signed_language_and_escapes_toolbar(reader):
    _, token = _device(reader)
    auth = {'Authorization': f'Bearer {token}'}
    url = '/api/purifier/ticket'
    assert reader.get(url + '?lang=fr', headers=auth).status_code == 422
    ticket = reader.get(url + '?lang=en', headers=auth).json()['ticket']
    response = reader.get('/p/blog.example/a', params={'_pt': ticket}, headers={'Accept-Language': 'zh-CN'})
    assert response.history[0].cookies['condenser_reader_lang'] == 'en'
    assert 'Reader view' in response.text and 'Original &lt;b&gt;&amp;' in response.text
    assert 'Original <b>' not in response.text
    assert {'Cookie', 'Accept-Language'}.issubset(response.headers['vary'].split(', '))
    assert 'Full page' in reader.get('/p/blog.example/a?_mode=proxy').text
    # Same URL after switching to an older client. Both the cookie and cache must change.
    ticket = reader.get(url, headers=auth).json()['ticket']
    zh = reader.get('/p/blog.example/a', params={'_pt': ticket}, headers={'Accept-Language': 'en'})
    assert '阅读模式' in zh.text and '原网页 ↗' in zh.text
    reader.post('/api/auth/logout')
    assert 'condenser_reader_lang' not in reader.cookies


def test_pre_language_ticket_overrides_english_header(reader):
    device, _ = _device(reader)
    signer = crypto.TimestampSigner('secret', salt='condenser-purifier-ticket')
    legacy = signer.sign(str(device).encode()).decode()
    r = reader.get('/p/blog.example/a', params={'_pt': legacy}, headers={'Accept-Language': 'en'})
    assert r.status_code == 200 and '阅读模式' in r.text
    assert r.history[0].cookies['condenser_reader_lang'] == 'zh'


@pytest.mark.parametrize(
    ('header', 'label'),
    [
        ('zh-Hans;q=0.6,en-US;q=0.9', 'Sign in'),
        ('fr,zh-TW,en;q=0.5', '需要登录'),
        ('ja', 'Sign in'),
        ('zh;q=0', 'Sign in'),
    ],
)
def test_header_negotiation_on_unauthorized_html(reader, header, label):
    for url in ('/p/blog.example/a', '/pa/blog.example/file'):
        r = reader.get(url, headers={'Accept-Language': header})
        assert r.status_code == 401 and label in r.text
        assert 'Cookie' in r.headers['vary'] and 'Accept-Language' in r.headers['vary']


def test_english_hidden_until_release(reader, monkeypatch):
    monkeypatch.setattr(i18n, 'RELEASED', {'zh'})
    assert '需要登录' in reader.get('/p/blog.example/a', headers={'Accept-Language': 'en'}).text


def test_x_cache_and_compact_counts_follow_language(reader, monkeypatch):
    from condenser.routers import purifier as router

    _login(reader)
    payload = _load('reply')
    payload['status']['likes'] = 1200000
    monkeypatch.setattr(router, '_fetch_x', _fx(payload))
    url = '/p/x.com/example/status/1770888775830262034'
    assert '120万 喜欢' in reader.get(url, headers={'Accept-Language': 'zh'}).text
    assert '1.2M likes' in reader.get(url, headers={'Accept-Language': 'en'}).text
    assert '1.2万 喜欢' in purifier_x._Markup(str, str, '').meta({'likes': 12000}, focus=True)


@pytest.mark.parametrize('missing', ['x.compactLarge', 'x.likes_other'])
def test_numeric_scale_suffix_and_label_fall_back_together(reader, monkeypatch, missing):
    monkeypatch.delitem(i18n.CATALOGS['en'], missing)
    token = i18n.reader_language.set('en')
    try:
        assert '120万 喜欢' in purifier_x._Markup(str, str, '').meta({'likes': 1200000}, focus=True)
    finally:
        i18n.reader_language.reset(token)
