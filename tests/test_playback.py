"""Offline playback contract: exercise the real ASGI routes down to the HTTP transport."""

import asyncio
import hashlib
import json
import logging
import random
import socket
from datetime import datetime
from pathlib import Path

import httpx
import pytest
from fastapi.testclient import TestClient

from condenser import db
from condenser.app import create_app

FIXTURE = Path(__file__).parents[1] / 'ios/CondenserKit/Tests/CondenserKitTests/Fixtures/timeline_page_x.json'
MAIN = '2080466972039622848'
QUOTE = '2076460501123653774'
MAIN_HASH = '772ba1a6c85bab5e330bde8b711e04ff11d5c12be4d87235a4db85d3793ab225'
QUOTE_HASH = 'b83525ef98e48f04cf052f0000985ce634c01cbe258e031fa609823e31c3580d'
TWEET = next(i['x'] for i in json.loads(FIXTURE.read_text())['items'] if i['key'] == f'x:{MAIN}')
MAIN_VIDEO = TWEET['media'][0]
QUOTE_VIDEO = TWEET['quote']['media'][0]
MOVIE = b'\x00\x00\x00\x18ftypisom' + random.Random(42).randbytes(4096)
CLIPS = {httpx.URL(v['videoUrl']).path: data for v, data in [(MAIN_VIDEO, MOVIE), (QUOTE_VIDEO, MOVIE[::-1])]}
MAX = 2 * 1024 * 1024


def path(part='main', index=0, owner=MAIN, digest=MAIN_HASH):
    return f'/api/playback/x/{MAIN}/{part}/{index}?expected_tweet_id={owner}&expected_media_id={digest}'


def archive(tweet_id, media, quote_id=None):
    db.upsert_x_tweet(
        dict(
            id=int(tweet_id),
            fetched_at=datetime(2026, 12, 27),
            media=json.dumps(media),
            quote_of=int(quote_id) if quote_id else None,
        )
    )


class Body(httpx.AsyncByteStream):
    def __init__(self, data):
        self.data = data
        self.closed = False
        self.started = False

    async def __aiter__(self):
        self.started = True
        for i in range(0, len(self.data), 53):
            yield self.data[i : i + 53]

    async def aclose(self):
        self.closed = True


class CDN:
    def __init__(self):
        self.requests = []
        self.addresses = ['1.1.1.1']

    async def resolve(self, loop, host, port, **kwargs):
        assert (host, port) == ('video.twimg.com', 443)
        return [(socket.AF_INET, socket.SOCK_STREAM, 6, '', (ip, port)) for ip in self.addresses]

    def reply(self, request):
        video = CLIPS[request.url.path]
        left, right = request.headers['range'].removeprefix('bytes=').split('-')
        start = int(left) if left else max(0, len(video) - int(right))
        end = min(int(right) + 1, len(video)) if left and right else len(video)
        if start >= len(video):
            return httpx.Response(416, headers={'Content-Range': f'bytes */{len(video)}'}, stream=Body(b''))
        headers = {
            'Content-Type': 'video/mp4',
            'Content-Length': str(end - start),
            'Content-Range': f'bytes {start}-{end - 1}/{len(video)}',
        }
        return httpx.Response(206, headers=headers, stream=Body(video[start:end]))


@pytest.fixture
def cdn(monkeypatch):
    service = CDN()

    async def fetch(transport, request):
        service.requests.append(request)
        return service.reply(request)

    async def resolve(loop, host, port, **kwargs):
        return await service.resolve(loop, host, port, **kwargs)

    monkeypatch.setattr(httpx.AsyncHTTPTransport, 'handle_async_request', fetch)
    monkeypatch.setattr(asyncio.BaseEventLoop, 'getaddrinfo', resolve)
    return service


@pytest.fixture
def client(env, monkeypatch, cdn):
    monkeypatch.setenv('CONDENSER_CLEANUP_X_ENABLED', 'false')
    with TestClient(create_app()) as c:
        assert c.post('/api/auth/login', json={'password': 'pw'}).status_code == 200
        archive(MAIN, [MAIN_VIDEO], QUOTE)
        archive(QUOTE, [QUOTE_VIDEO])
        yield c


def test_head_probes_a_single_byte_then_seeks_match_local_file(client, cdn):
    head = client.head(path())
    assert head.status_code == 200
    assert head.headers['content-type'] == 'video/mp4'
    assert head.headers['content-length'] == str(len(MOVIE))
    assert head.headers['accept-ranges'] == 'bytes'
    assert head.content == b''
    assert [r.headers['range'] for r in cdn.requests] == ['bytes=0-0']

    rng = random.Random(20261227)
    ranges = [('0-0', 0, 1), ('3-', 3, len(MOVIE)), ('-7', len(MOVIE) - 7, len(MOVIE))]
    for _ in range(16):
        start = rng.randrange(len(MOVIE))
        end = start + rng.randint(1, len(MOVIE))
        ranges.append((f'{start}-{end - 1}', start, min(end, len(MOVIE))))
    for spec, start, end in ranges:
        got = client.get(path(), headers={'Range': 'bytes=' + spec})
        assert got.status_code == 206
        assert got.headers['content-range'] == f'bytes {start}-{end - 1}/{len(MOVIE)}'
        assert got.headers['content-length'] == str(end - start)
        assert got.headers['content-type'] == 'video/mp4'
        assert got.headers['accept-ranges'] == 'bytes'
        assert 'no-store' in got.headers['cache-control']
        assert 'content-encoding' not in got.headers
        assert got.content == MOVIE[start:end]


def test_identity_order_and_snapshot(client, cdn):
    quote = path('quote', 0, QUOTE, QUOTE_HASH)
    headers = {'Range': 'bytes=11-88'}
    for url, clip in [(path(), MOVIE), (quote, MOVIE[::-1])]:
        assert client.get(url, headers=headers).content == clip[11:89]
    db.add_saved_item('x', int(MAIN), 0, TWEET)
    # A newer archive wins even if the old snapshot still matches the request.
    rng = random.Random(8323)
    for _ in range(8):
        media = [{'type': 'photo'}, None, {'type': 'video'}, QUOTE_VIDEO, MAIN_VIDEO]
        rng.shuffle(media)
        archive(MAIN, media)
        actual = media.index(MAIN_VIDEO)
        assert client.get(path(index=actual), headers=headers).content == MOVIE[11:89]
        assert client.head(path(index=(actual + 1) % len(media))).status_code == 409
        assert client.head(quote).status_code == 409
    db.XTweet.delete().execute()
    for url, clip in [(path(), MOVIE), (quote, MOVIE[::-1])]:
        assert client.get(url, headers=headers).content == clip[11:89]
    db.delete_saved_item('x', int(MAIN))
    assert client.head(quote).status_code == 404
    assert client.get(path(), headers=headers).status_code == 404


def test_missing_quote_row_can_only_replay_same_reference_from_main_snapshot(client, cdn):
    quote = path('quote', 0, QUOTE, QUOTE_HASH)
    db.XTweet.delete().where(db.XTweet.id == int(QUOTE)).execute()
    assert client.head(quote).status_code == 404
    db.add_saved_item('x', int(MAIN), 0, TWEET)
    assert client.get(quote, headers={'Range': 'bytes=1-3'}).content == MOVIE[::-1][1:4]
    archive(MAIN, [MAIN_VIDEO], '42')
    assert client.head(quote).status_code == 409
    assert len(cdn.requests) == 1


def test_reject_changed_owners_missing_and_malformed_locations(client, cdn):
    for url in [path(owner=QUOTE), path(index=1), path(digest=QUOTE_HASH), path('quote', 0, MAIN, QUOTE_HASH)]:
        assert client.head(url).status_code == 409
    for url in [
        path('bad'),
        path(index=-1),
        path().split('?')[0],
        path().replace(MAIN, '9' * 22),
        path() + '&expected_media_id=' + MAIN_HASH,
        path() + '&url=https://video.twimg.com/a.mp4',
    ]:
        assert client.head(url).status_code == 422
    archive(MAIN, [], MAIN)
    assert client.head(path('quote', 0, QUOTE, QUOTE_HASH)).status_code == 409
    assert client.head(path()).status_code == 409
    assert not cdn.requests


def test_only_authenticated_requests_use_the_archive_and_never_forward_credentials(client, cdn, caplog):
    device = client.post('/api/auth/device', json={'name': 'phone'}).json()
    token = device['token']
    encoded = '/a%20b/c%2Fd.mp4'
    digest = '2011fe3b65a0a5e4c8ff5924bfb700811510f84efe0b3747bd198b2553c21455'
    archive(MAIN, [{'type': 'video', 'videoUrl': 'https://video.twimg.com:443' + encoded + '?sig=private#ignore'}])
    cdn.reply = lambda req: httpx.Response(
        206,
        headers={
            'Content-Range': 'bytes 1-2/123',
            'Content-Length': '2',
            'Content-Type': 'video/mp4',
            'Set-Cookie': 'disallowed=abc',
            'X-From-Upstream': 'secret',
        },
        stream=Body(b'ok'),
    )
    caplog.set_level(logging.INFO)
    headers = {'Range': 'bytes=1-2', 'Authorization': f'Bearer {token}', 'X-Test': 'secret', 'Referer': 'secret'}
    reply = client.get(path(digest=digest), headers=headers)
    assert reply.content == b'ok'
    assert 'set-cookie' not in reply.headers and 'x-from-upstream' not in reply.headers
    assert 'sig=private' not in caplog.text and token not in caplog.text
    (req,) = cdn.requests
    assert req.url.host == '1.1.1.1' and req.url.raw_path == b'/a%20b/c%2Fd.mp4?sig=private'
    assert req.extensions['sni_hostname'] == req.headers['host'] == 'video.twimg.com'
    assert req.method == 'GET' and req.headers['accept-encoding'] == 'identity'
    assert set(req.headers) == {'host', 'range', 'accept-encoding'}
    assert all(0 < v <= 20 for v in req.extensions['timeout'].values())
    assert client.delete(f'/api/auth/devices/{device["id"]}').status_code == 200
    assert client.get(path(digest=digest), headers=headers).status_code == 401
    client.cookies.clear()
    assert client.get(path()).status_code == client.head(path()).status_code == 401
    assert len(cdn.requests) == 1


def test_open_ended_big_file_cannot_fetch_or_buffer_the_whole_movie(client, cdn):
    length = MAX + 1
    body = Body(b'never read')
    cdn.reply = lambda req: httpx.Response(
        206,
        headers={
            'Content-Type': 'video/mp4',
            'Content-Range': f'bytes 0-{MAX - 1}/{length}',
            'Content-Length': str(MAX),
        },
        stream=body,
    )
    response = client.get(path(), headers={'Range': 'bytes=0-'})
    assert response.status_code == 416 and response.headers['content-range'] == f'bytes */{length}'
    assert cdn.requests[0].headers['range'] == f'bytes=0-{MAX - 1}'
    assert body.closed and not body.started


def test_only_public_pinned_https_mp4_is_fetchable(client, cdn):
    for address in [
        'http://video.twimg.com/a.mp4',
        'https://video.twimg.com.evil.example/a.mp4',
        'https://video.twimg.com@elsewhere/a.mp4',
        'https://@video.twimg.com/a.mp4',
        'https://video.twimg.com:444/a.mp4',
        'https://video.twimg.com/a.m3u8',
        'https://video.twimg.com/../a.mp4',
        'https://video.twimg.com/a.mp4\n',
        'https://[broken/a.mp4',
    ]:
        archive(MAIN, [{'type': 'video', 'videoUrl': address}])
        digest = hashlib.sha256(('/' + address.split('/', 3)[-1]).encode()).hexdigest()
        assert client.head(path(digest=digest)).status_code == 415
    archive(MAIN, [MAIN_VIDEO])
    for ip in [
        '127.0.0.1',
        '10.1.2.3',
        '100.64.0.1',
        '169.254.169.254',
        '::1',
        'ff02::1',
        '::ffff:127.0.0.1',
        'fec0::1',
    ]:
        cdn.addresses = [ip, '1.1.1.1']
        assert client.head(path()).status_code == 502
    assert not cdn.requests


def test_range_required_single_and_bounded(client, cdn):
    for value in [
        '',
        'items=1-4',
        'bytes=0-1,3-4',
        'bytes=4-1',
        'bytes=-',
        'bytes=-0',
        'bytes=١-٢',
        'bytes=' + '9' * 5000 + '-',
        f'bytes=0-{MAX}',
        f'bytes=-{MAX + 1}',
    ]:
        headers = {'Range': value.encode()} if value else {}
        assert client.get(path(), headers=headers).status_code == 416
    assert client.get(path(), headers=[('Range', 'bytes=1-2'), ('Range', 'bytes=4-5')]).status_code == 416
    assert not cdn.requests
    response = client.get(path(), headers={'Range': f'bytes={len(MOVIE)}-'})
    assert response.status_code == 416
    assert response.headers['content-range'] == f'bytes */{len(MOVIE)}'
    assert len(cdn.requests) == 1


def test_upstream_rejections_and_lies_never_start_successful_playback(client, cdn, caplog):
    ok = {'Content-Length': '2', 'Content-Type': 'video/mp4', 'Content-Range': 'bytes 1-2/80'}
    cases = [(status, {}, b'') for status in (200, 302, 401, 403, 404, 410, 429, 500)]
    cases += [
        (206, changes, b'ab')
        for changes in [
            {'Content-Type': 'text/html'},
            {'Content-Encoding': 'gzip'},
            {'Content-Length': '3'},
            {'Content-Range': 'bytes 2-3/80'},
            {'Content-Range': 'bytes 1-2/2'},
            {'Content-Range': 'bad'},
        ]
    ]
    for status, changes, data in cases + [(206, {}, b'a'), (206, {}, b'abc')]:
        body = Body(data)
        headers = {**ok, 'Location': 'https://video.twimg.com/a.mp4?sig=private', **changes}
        cdn.reply = lambda req: httpx.Response(status, headers=headers, stream=body)
        response = client.get(path(), headers={'Range': 'bytes=1-2'})
        assert response.status_code in (415, 502)
        assert 'location' not in response.headers and 'sig=private' not in response.text
        assert body.closed and (not body.started or (status == 206 and not changes))
    assert len(cdn.requests) == len(cases) + 2
    assert client.head(path()).status_code == 502

    def fail(req):
        raise httpx.ReadTimeout('https://video.twimg.com/a.mp4?sig=private')

    cdn.reply = fail
    assert client.head(path()).status_code == 504
    assert 'sig=private' not in caplog.text


def test_disconnect_during_read_cancels_upstream_and_returns_slot(client, cdn):
    # Drive ASGI on the portal loop so disconnect can arrive *before* any response.
    entered = asyncio.Event()
    disconnected = asyncio.Event()

    class Blocked(Body):
        async def __aiter__(self):
            entered.set()
            yield b'a'
            await asyncio.Future()

    body = Blocked(b'')
    cdn.reply = lambda req: httpx.Response(
        206, stream=body, headers={'Content-Range': 'bytes 0-1/90', 'Content-Length': '2', 'Content-Type': 'video/mp4'}
    )
    url = client.build_request('GET', path(), headers={'Range': 'bytes=0-1'})
    scope = {
        'type': 'http',
        'method': 'GET',
        'path': url.url.path,
        'query_string': url.url.query,
        'headers': [(name.lower(), value) for name, value in url.headers.raw],
        'http_version': '1.1',
        'scheme': 'http',
        'root_path': '',
    }

    async def receive():
        await disconnected.wait()
        return {'type': 'http.disconnect'}

    async def send(message):
        assert message.get('status', 499) != 206

    async def run():
        slots = client.app.state.playback_slots
        for _ in range(3):
            await slots.acquire()
        pending = asyncio.create_task(client.app(scope, receive, send))
        await asyncio.wait_for(entered.wait(), timeout=2)
        assert slots.locked()
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=client.app)) as other:
            assert (await other.head(url.url, headers=url.headers)).status_code == 503
        disconnected.set()
        await asyncio.wait_for(pending, timeout=2)
        assert body.closed and not slots.locked()
        for _ in range(3):
            slots.release()

    client.portal.call(run)
    assert len(cdn.requests) == 1
