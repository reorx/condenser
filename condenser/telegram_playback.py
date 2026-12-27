"""Read one Telegram attachment range without going through get_media's sequential stream."""

import re

from fastapi import HTTPException, Response
from telethon import TelegramClient
from telethon.tl import types

from .playback import MAX_OFFSET, ByteRange, playback_response

# GetFile requires aligned offsets and block sizes. Powers of two also keep
# requests inside a single MiB. Never start a long seek at byte zero.
MIN_BLOCK = 4096
MAX_BLOCK = 256 * 1024
MIME_HEADER = 'X-Attachment-Content-Type'
MP4_CODECS = {'h264', 'avc', 'avc1', 'h265', 'hevc', 'hev1', 'hvc1', 'av1', 'av01'}


def _video(message, channel_id: int, message_id: int) -> types.Document:
    # A stored @username can have changed hands since the archive was written.
    if message is None or message.id != message_id or getattr(message.peer_id, 'channel_id', None) != channel_id:
        raise HTTPException(404, 'telegram message unavailable')
    media = message.media
    if not isinstance(media, types.MessageMediaDocument) or not isinstance(media.document, types.Document):
        raise HTTPException(415, 'unsupported telegram attachment')
    doc = media.document
    mime = (doc.mime_type or '').strip().lower()
    video = next((a for a in doc.attributes if isinstance(a, types.DocumentAttributeVideo)), None)
    # Older attachments omit this optional hint. AVPlayer still has to verify device support.
    codec = (getattr(video, 'video_codec', None) or '').lower().partition('.')[0]
    # Neither a filename nor a document flag proves this is video.
    if (
        mime != 'video/mp4'
        or video is None
        or (codec and codec not in MP4_CODECS)
        or not doc.size
        or not 0 < doc.size <= MAX_OFFSET
    ):
        headers = {}
        if len(mime) <= 100 and re.fullmatch(r'[a-z0-9][a-z0-9.+_-]*/[a-z0-9][a-z0-9.+_-]*', mime):
            headers[MIME_HEADER] = mime
        raise HTTPException(415, 'unsupported telegram attachment', headers=headers)
    return doc


async def _read(client: TelegramClient, doc: types.Document, first: int, last: int) -> bytes:
    length = last - first + 1
    block = min(MAX_BLOCK, max(MIN_BLOCK, 1 << (length - 1).bit_length()))
    offset = first // block * block
    count = (last - offset) // block + 1  # Telethon limit counts chunks, not bytes.
    data = bytearray()
    # __aexit__ closes the iterator even when cancelled or stopped before EOF,
    # returning any borrowed cross-DC sender to Telethon.
    async with client.iter_download(doc, offset=offset, request_size=block, limit=count) as chunks:
        async for chunk in chunks:
            if len(chunk) != min(block, doc.size - offset):
                raise HTTPException(502, 'invalid telegram block')
            data.extend(chunk[max(0, first - offset) : last - offset + 1])
            offset += block
            if offset > last:
                break
    if len(data) != length:
        raise HTTPException(502, 'incomplete telegram range')
    return bytes(data)


async def fetch(
    client: TelegramClient, handle: str | int, channel_id: int, message_id: int, requested: ByteRange | None
) -> Response:
    message = await client.get_messages(handle, ids=message_id)
    doc = _video(message, channel_id, message_id)
    if not callable(getattr(client, 'iter_download', None)):
        raise HTTPException(415, 'telegram range unavailable', headers={MIME_HEADER: 'video/mp4'})
    # Prove that a seek to the final byte works before promising range support.
    first, last = requested.resolve(doc.size) if requested else (doc.size - 1, doc.size - 1)
    data = await _read(client, doc, first, last)
    return playback_response(requested, doc.size, data)
