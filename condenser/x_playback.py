"""X media from the archive only. No caller-provided URLs, redirects, cookies or signed URL logs."""

import asyncio
import hashlib
import ipaddress
import re
import socket
from contextlib import aclosing
from urllib.parse import urlsplit

import httpx
from fastapi import HTTPException, Response

from . import db
from .playback import MAX_BYTES, MAX_CONCURRENT, MAX_OFFSET, ByteRange, playback_response, unsatisfiable

HOST = 'video.twimg.com'
PROBE = ByteRange(0, 0)


def x_transport() -> httpx.AsyncHTTPTransport:
    # Pool TLS connections only. No AsyncClient cookie jar, redirects or INFO request URL logging.
    return httpx.AsyncHTTPTransport(trust_env=False, retries=0, limits=httpx.Limits(max_connections=MAX_CONCURRENT))


def _mp4(raw: str) -> httpx.URL:
    if len(raw) > 8192 or not raw.isascii() or not raw.isprintable() or ' ' in raw or '\\' in raw:
        raise HTTPException(415, 'unsupported video URL')
    parts = urlsplit(raw)
    if (
        parts.scheme != 'https'
        or parts.netloc.lower() not in (HOST, HOST + ':443')
        or not parts.path.lower().endswith('.mp4')
        or re.search(r'%(?![a-fA-F0-9]{2})', parts.path)
    ):
        raise HTTPException(415, 'unsupported video URL')
    url = httpx.URL(raw).copy_with(fragment=None)
    # Reject ambiguous paths that would be normalized differently in transit.
    if url.raw_path.split(b'?', 1)[0] != parts.path.encode():
        raise HTTPException(415, 'unsupported video URL')
    return url


def locate(tweet_id: str, part: str, index: int, expected_tweet_id: str, expected_media_id: str) -> httpx.URL:
    if int(tweet_id) > MAX_OFFSET:
        raise HTTPException(422, 'invalid tweet id')
    tweet = db.x_playback_payload(tweet_id, expected_tweet_id if part == 'quote' else None)
    if tweet is None:
        raise HTTPException(404, 'tweet not found')
    changed = HTTPException(409, 'video changed, reopen the post')
    if not isinstance(tweet, dict) or tweet.get('id') != tweet_id:
        raise changed
    owner = tweet if part == 'main' else tweet.get('quote')
    if not isinstance(owner, dict) or owner.get('id') != expected_tweet_id:
        raise changed
    media = owner.get('media')
    if not isinstance(media, list) or index >= len(media) or not isinstance(media[index], dict):
        raise changed
    item = media[index]
    raw = item.get('videoUrl')
    if item.get('type') not in ('video', 'animated_gif') or not isinstance(raw, str) or not raw:
        raise changed
    url = _mp4(raw)
    if hashlib.sha256(url.raw_path.split(b'?', 1)[0]).hexdigest() != expected_media_id:
        raise changed
    return url


def _public(ip: ipaddress.IPv4Address | ipaddress.IPv6Address) -> bool:
    if not ip.is_global or ip.is_multicast or ip.is_reserved:
        return False
    # Older ipaddress versions classify even the deprecated site-local range as global.
    return not isinstance(ip, ipaddress.IPv6Address) or not ip.is_site_local


async def _public_ip() -> str:
    records = await asyncio.get_running_loop().getaddrinfo(HOST, 443, type=socket.SOCK_STREAM)
    addresses = [ipaddress.ip_address(record[4][0]) for record in records]
    if not addresses or not all(map(_public, addresses)):
        raise HTTPException(502, 'invalid video host')
    # Prefer IPv4 on dual-stack deployments. Pin the checked address to prevent a second DNS lookup.
    return str(min(addresses, key=lambda ip: ip.version))


def _range_header(span: ByteRange) -> str:
    if span.start is None:
        return f'bytes=-{span.end}'
    end = span.end if span.end is not None else min(MAX_OFFSET, span.start + MAX_BYTES - 1)
    return f'bytes={span.start}-{end}'


def _validate(response: httpx.Response, span: ByteRange) -> tuple[int, int]:
    bad = HTTPException(502, 'invalid video response')
    content_range = response.headers.get('content-range', '')
    if response.status_code == 416:
        rejected = re.fullmatch(r'bytes \*/([0-9]{1,19})', content_range)
        if rejected and span.start is not None and 0 < int(rejected[1]) <= span.start:
            raise unsatisfiable(int(rejected[1]))
    if response.status_code != 206 or response.headers.get('content-encoding', 'identity').lower() != 'identity':
        raise bad
    if response.headers.get('content-type', '').partition(';')[0].strip().lower() != 'video/mp4':
        raise HTTPException(415, 'unsupported video type')
    match = re.fullmatch(r'bytes ([0-9]{1,19})-([0-9]{1,19})/([0-9]{1,19})', content_range)
    if not match:
        raise bad
    start, end, total = map(int, match.groups())
    if (start, end) != span.resolve(total):
        raise bad
    length = end - start + 1
    if response.headers.get('content-length') != str(length):
        raise bad
    return total, length


async def fetch(transport: httpx.AsyncHTTPTransport, url: httpx.URL, requested: ByteRange | None) -> Response:
    # A one-byte range proves seek support on HEAD. Never issue an unbounded upstream GET.
    span = requested or PROBE
    upstream = httpx.Request(
        'GET',
        url.copy_with(host=await _public_ip()),
        headers={'Host': HOST, 'Range': _range_header(span), 'Accept-Encoding': 'identity'},
        extensions={'sni_hostname': HOST, 'timeout': httpx.Timeout(10, connect=5).as_dict()},
    )
    async with aclosing(await transport.handle_async_request(upstream)) as response:
        total, length = _validate(response, span)
        data = bytearray()
        async for chunk in response.aiter_raw():
            if len(data) + len(chunk) > length:
                raise HTTPException(502, 'excess video data')
            data.extend(chunk)
        if len(data) != length:
            raise HTTPException(502, 'incomplete video range')
    return playback_response(requested, total, bytes(data))
