"""Telegram playback against Telethon's installed iter_download and an offline MTProto file."""

import asyncio
import random
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest
from fastapi.testclient import TestClient
from telethon import TelegramClient, errors
from telethon.tl import functions, types

from condenser import db, records
from condenser.app import create_app
from condenser.items import parse_key
from tests.conftest import BASE, md, seed_channel, seed_messages

URL = '/api/playback/telegram/77/6'
MIME = 'X-Attachment-Content-Type'
MOVIE = random.Random(77).randbytes(3 * 1024 * 1024 + 111)


def message():
    video = types.DocumentAttributeVideo(duration=12, w=640, h=360, supports_streaming=True)
    doc = types.Document(
        id=60,
        access_hash=1,
        file_reference=b'ref',
        date=BASE,
        mime_type='video/mp4',
        size=len(MOVIE),
        dc_id=2,
        attributes=[video],
    )
    return SimpleNamespace(id=6, peer_id=types.PeerChannel(77), media=types.MessageMediaDocument(document=doc))


@pytest.fixture
def telegram(env):
    with TestClient(create_app()) as c:
        assert c.post('/api/auth/login', json={'password': 'pw'}).status_code == 200
        seed_channel(77, 'Test', username='sample')
        db.add_subscription(77)
        seed_messages(
            [
                md(77, 5, 0, grouped_id=12, has_media=True, media_type='photo'),
                md(77, 6, 0, grouped_id=12, has_media=True, media_type='document'),
                md(77, 7, 0),
            ]
        )
        calls = []

        async def read(sender, req):
            assert isinstance(req, functions.upload.GetFileRequest)
            assert req.location.id == 60
            assert req.offset % req.limit == 0 and 4096 <= req.limit <= 512 * 1024
            calls.append((req.offset, req.limit))
            return SimpleNamespace(bytes=MOVIE[req.offset : req.offset + req.limit])

        # Real Telethon iterator and chunk/offset conversion, replacing only the network.
        client = TelegramClient(None, 1, 'hash')
        client.get_messages = AsyncMock(return_value=message())
        client._borrow_exported_sender = AsyncMock(return_value=object())
        client._return_exported_sender = AsyncMock()
        client._call = read
        c.app.state.tg.service = SimpleNamespace(client=client, is_authorized=True, disconnect=AsyncMock())
        yield c, client, calls


def test_head_verifies_seek_then_gets_use_absolute_offsets(telegram):
    c, client, calls = telegram
    head = c.head(URL)
    assert head.status_code == 200
    assert head.headers['content-length'] == str(len(MOVIE))
    assert head.headers['content-type'] == 'video/mp4'
    assert head.headers['accept-ranges'] == 'bytes'
    assert not head.content
    client.get_messages.assert_awaited_once_with('@sample', ids=6)
    assert calls == [(len(MOVIE) - 111, 4096)]

    rng = random.Random(20261227)
    ranges = [(0, 1), (4095, 4097), (len(MOVIE) - 1, len(MOVIE) + 10), (77, 77 + 2 * 1024 * 1024)]
    for _ in range(12):
        start = rng.randrange(len(MOVIE))
        ranges.append((start, start + rng.randrange(1, 400000)))
    for start, end in ranges:
        calls.clear()
        response = c.get(URL, headers={'Range': f'bytes={start}-{end - 1}'})
        assert response.status_code == 206
        assert response.content == MOVIE[start:end]
        assert response.headers['content-range'] == f'bytes {start}-{min(end, len(MOVIE)) - 1}/{len(MOVIE)}'
        assert response.headers['content-length'] == str(len(response.content))
        assert calls[0][0] <= start < calls[0][0] + calls[0][1]
        assert calls[-1][0] < min(end, len(MOVIE))
        assert client._borrow_exported_sender.await_count == client._return_exported_sender.await_count
    calls.clear()
    assert c.get(URL, headers={'Range': 'bytes=-7'}).content == MOVIE[-7:]
    calls.clear()
    invalid = c.get(URL, headers={'Range': f'bytes={len(MOVIE)}-'})
    assert invalid.status_code == 416 and invalid.headers['content-range'] == f'bytes */{len(MOVIE)}'
    assert not calls


def test_only_auth_and_readable_archived_attachments_reach_telegram(telegram):
    c, client, _ = telegram
    assert c.head(URL, headers={'Authorization': 'Bearer bad'}).status_code == 401
    assert c.get(URL, headers={'Range': 'bytes=0-2,4-6'}).status_code == 416
    for bad in (URL + '?url=other', URL.replace('77', '-1'), URL.replace('77', '9' * 21), URL.replace('/6', '/0')):
        assert c.head(bad).status_code == 422
    for missing in (URL.replace('77', '78'), URL.replace('/6', '/7'), URL.replace('/6', '/9')):
        assert c.head(missing).status_code == 404
    key = parse_key('tg:77:5')
    db.hide_item(key)
    assert c.head(URL).status_code == 404
    db.unhide_item(key)
    assert c.post('/api/filters', json={'pattern': 'x', 'channel_id': 77}).status_code == 200
    assert c.head(URL).status_code == 404
    c.cookies.clear()
    assert c.head(URL).status_code == c.get(URL, headers={'Range': 'bytes=1-2'}).status_code == 401
    client.get_messages.assert_not_awaited()


def test_only_the_exact_child_of_the_saved_album_survives_a_reset(telegram):
    c, client, _ = telegram
    snapshot = records.build_snapshot(77, 5)
    db.add_saved_item('telegram', 77, 5, snapshot)
    db.delete_channel_messages(77)
    db.delete_subscription(77)
    assert c.get(URL, headers={'Range': 'bytes=12-23'}).content == MOVIE[12:24]
    assert c.head(URL.replace('/6', '/8')).status_code == 404
    db.add_saved_item('telegram', 78, 5, snapshot)
    assert c.head(URL.replace('77', '78')).status_code == 404
    db.delete_saved_item('telegram', 77, 5)
    assert c.head(URL).status_code == 404
    client.get_messages.assert_awaited_once_with('@sample', ids=6)


def test_private_channel_uses_numeric_handle_and_rechecks_live_identity(telegram):
    c, client, calls = telegram
    seed_channel(88, 'Private')
    seed_messages([md(88, 6, 0, has_media=True, media_type='document')])
    private = URL.replace('77', '88')
    item = client.get_messages.return_value
    # A re-assigned username or stale peer must never select a different channel.
    assert c.head(private).status_code == 404
    item.peer_id = types.PeerChannel(88)
    item.id = 7
    assert c.head(private).status_code == 404
    assert not calls
    item.id = 6
    assert c.head(private).status_code == 200
    client.get_messages.assert_called_with(88, ids=6)


def test_unsupported_attachment_returns_only_safe_mime_without_downloading(telegram):
    c, client, calls = telegram
    unsupported = types.DocumentAttributeVideo(duration=2, w=1, h=1, video_codec='unknown')
    for mime, attrs, size, hint in [
        ('application/pdf', [], 400, 'application/pdf'),
        ('video/mp4', [], 400, 'video/mp4'),
        ('video/webm', message().media.document.attributes, 400, 'video/webm'),
        ('video/mp4', message().media.document.attributes, 0, 'video/mp4'),
        ('video/mp4', [unsupported], 400, 'video/mp4'),
        ('application/pdf\r\nX-Injected: yes', [], 10, None),
        ('application/' + 'p' * 90, [], 10, None),
        ('', [], 10, None),
    ]:
        doc = client.get_messages.return_value.media.document
        doc.mime_type, doc.attributes, doc.size = mime, attrs, size
        result = c.head(URL)
        assert result.status_code == 415
        assert result.headers.get(MIME) == hint
        assert 'accept-ranges' not in result.headers and 'x-injected' not in result.headers
    client.get_messages.return_value.media = types.MessageMediaPhoto()
    assert c.get(URL, headers={'Range': 'bytes=5-9'}).status_code == 415
    client.get_messages.return_value = message()
    client.iter_download = None
    result = c.head(URL)
    assert result.status_code == 415 and result.headers[MIME] == 'video/mp4'
    assert not calls


def test_invalid_probe_short_stream_timeout_and_media_errors_never_become_site_401(telegram):
    c, client, calls = telegram
    original = client._call
    client._call = AsyncMock(return_value=SimpleNamespace(bytes=b'bad'))
    assert c.head(URL).status_code == 502
    assert c.get(URL, headers={'Range': 'bytes=500-900'}).status_code == 502
    client._call = AsyncMock(side_effect=errors.FileReferenceExpiredError(None))
    assert c.head(URL).status_code == 502
    assert client._call.await_count == 1
    assert client._borrow_exported_sender.await_count == client._return_exported_sender.await_count
    client._call = original
    client.get_messages.return_value = None
    assert c.head(URL).status_code == 404
    for error, status in [
        (errors.MessageIdInvalidError(None), 404),
        (errors.ChannelPrivateError(None), 404),
        (ValueError('unresolvable'), 404),
        (TimeoutError(), 504),
        (errors.AuthKeyUnregisteredError(None), 503),
    ]:
        client.get_messages.side_effect = error
        assert c.head(URL).status_code == status
    assert c.app.state.tg.service is None
    assert c.head(URL).status_code == 503
    assert c.get('/api/subscriptions').status_code == 200
    assert not calls


def test_disconnect_while_seeking_releases_the_telethon_sender(telegram):
    c, client, _ = telegram
    reading = asyncio.Event()
    cancelled = asyncio.Event()

    async def blocked(sender, req):
        reading.set()
        try:
            await asyncio.Future()
        finally:
            cancelled.set()

    client._call = blocked
    req = c.build_request('GET', URL, headers={'Range': 'bytes=77-200'})
    scope = {
        'type': 'http',
        'method': 'GET',
        'path': URL,
        'query_string': b'',
        'headers': [(name.lower(), value) for name, value in req.headers.raw],
        'http_version': '1.1',
        'scheme': 'http',
        'root_path': '',
    }

    async def disconnect():
        await reading.wait()
        return {'type': 'http.disconnect'}

    async def send(event):
        assert event.get('status', 499) == 499

    async def run():
        await asyncio.wait_for(c.app(scope, disconnect, send), timeout=2)

    c.portal.call(run)
    assert cancelled.is_set()
    client._return_exported_sender.assert_awaited_once()
