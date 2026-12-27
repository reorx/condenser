"""Authenticated playback: one bounded byte range per seek, across media sources."""

import asyncio
import re
from collections.abc import Callable, Coroutine
from dataclasses import dataclass

from fastapi import HTTPException, Request, Response

MAX_BYTES = 2 * 1024 * 1024
MAX_CONCURRENT = 4
TIMEOUT = 20
MAX_OFFSET = 2**63 - 1


def unsatisfiable(total: int | None = None) -> HTTPException:
    headers = {'Content-Range': f'bytes */{total}'} if total is not None else {}
    return HTTPException(416, 'one bounded byte range required', headers=headers)


@dataclass(frozen=True)
class ByteRange:
    """Inclusive. Missing start means suffix length in end. Missing end means through EOF."""

    start: int | None
    end: int | None

    def resolve(self, total: int) -> tuple[int, int]:
        if not 0 < total <= MAX_OFFSET:
            raise HTTPException(502, 'invalid video size')
        if self.start is None:
            return max(0, total - self.end), total - 1
        last = total - 1 if self.end is None else min(self.end, total - 1)
        if self.start > last or last - self.start >= MAX_BYTES:
            raise unsatisfiable(total)
        return self.start, last


def parse_range(request: Request) -> ByteRange | None:
    if request.method == 'HEAD':
        return None
    values = request.headers.getlist('range')
    if len(values) != 1:
        raise unsatisfiable()
    match = re.fullmatch(r'bytes=([0-9]{0,19})-([0-9]{0,19})', values[0].strip(), re.I | re.ASCII)
    if not match:
        raise unsatisfiable()
    left, right = match.groups()
    if not left:
        if not right or not 0 < int(right) <= MAX_BYTES:
            raise unsatisfiable()
        return ByteRange(None, int(right))
    start, end = int(left), int(right) if right else None
    if start > MAX_OFFSET or (end is not None and (end > MAX_OFFSET or not 0 <= end - start < MAX_BYTES)):
        raise unsatisfiable()
    return ByteRange(start, end)


def playback_response(
    requested: ByteRange | None, total: int, data: bytes = b'', media_type: str = 'video/mp4'
) -> Response:
    """HEAD sends only metadata. Check a complete segment *before* committing 206."""
    headers = {'Cache-Control': 'private, no-store', 'Accept-Ranges': 'bytes', 'X-Content-Type-Options': 'nosniff'}
    if not 0 < total <= MAX_OFFSET:
        raise HTTPException(502, 'invalid video size')
    if requested is None:
        headers['Content-Length'] = str(total)
        return Response(media_type=media_type, headers=headers)
    first, last = requested.resolve(total)
    if len(data) != last - first + 1:
        raise HTTPException(502, 'incomplete video range')
    headers['Content-Range'] = f'bytes {first}-{last}/{total}'
    return Response(data, status_code=206, media_type=media_type, headers=headers)


async def _disconnected(request: Request) -> None:
    while (await request.receive())['type'] != 'http.disconnect':
        pass


async def serve_playback(request: Request, fetch: Callable[[ByteRange | None], Coroutine]) -> Response:
    """Run a source's fetch(range_or_none) under a shared limit and cancel even during DNS / first byte."""
    requested = parse_range(request)
    slots = request.app.state.playback_slots
    if slots.locked():
        raise HTTPException(503, 'playback busy')
    async with slots:
        transfer = asyncio.create_task(fetch(requested))
        closed = asyncio.create_task(_disconnected(request))
        try:
            done, _ = await asyncio.wait((transfer, closed), timeout=TIMEOUT, return_when=asyncio.FIRST_COMPLETED)
            if closed in done:
                return Response(status_code=499)
            if transfer not in done:
                raise HTTPException(504, 'playback timeout')
            return transfer.result()
        finally:
            for task in (transfer, closed):
                if not task.done():
                    task.cancel()
            await asyncio.gather(transfer, closed, return_exceptions=True)
