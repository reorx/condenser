"""Seekable media, separate from the existing sequential /api/media endpoint."""

from functools import partial
from typing import Literal

import httpx
from fastapi import APIRouter, Depends, HTTPException, Path, Query, Request, Response
from telethon import errors

from .. import db, telegram_playback, x_playback
from ..auth import get_tg, require_auth
from ..errors import api_error
from ..playback import serve_playback
from ..tg import TgManager

router = APIRouter(prefix='/api/playback', tags=['playback'], dependencies=[Depends(require_auth)])
TWEET_ID = r'^[1-9][0-9]{0,18}$'


@router.head('/x/{tweet_id}/{part}/{index}')
@router.get('/x/{tweet_id}/{part}/{index}')
async def play_x(
    request: Request,
    part: Literal['main', 'quote'],
    tweet_id: str = Path(pattern=TWEET_ID),
    index: str = Path(pattern=r'^(0|[1-9][0-9]{0,8})$'),
    expected_tweet_id: str = Query(pattern=TWEET_ID),
    expected_media_id: str = Query(pattern=r'^[0-9a-f]{64}$'),
) -> Response:
    if len(request.query_params.multi_items()) != 2:
        raise HTTPException(422, 'unexpected playback parameters')
    try:
        url = x_playback.locate(tweet_id, part, int(index), expected_tweet_id, expected_media_id)
    except (ValueError, httpx.InvalidURL):
        raise HTTPException(415, 'unsupported video') from None
    fetch = partial(x_playback.fetch, request.app.state.x_video_transport, url)
    try:
        return await serve_playback(request, fetch)
    except (httpx.TimeoutException, TimeoutError):
        raise HTTPException(504, 'playback timeout') from None
    except (httpx.HTTPError, OSError):
        raise HTTPException(502, 'video unavailable') from None


@router.head('/telegram/{channel_id}/{message_id}')
@router.get('/telegram/{channel_id}/{message_id}')
async def play_telegram(
    request: Request,
    channel_id: int = Path(gt=0, le=2**63 - 1),
    message_id: int = Path(gt=0, le=2**31 - 1),
    tg: TgManager = Depends(get_tg),
) -> Response:
    if request.query_params:
        raise HTTPException(422, 'unexpected playback parameters')
    if not db.has_telegram_attachment(channel_id, message_id):
        raise HTTPException(404, 'telegram attachment not found')
    service = tg.service
    if service is None or not service.is_authorized:
        raise api_error(503, 'telegram_unauthorized', 'telegram not authorized')
    fetch = partial(telegram_playback.fetch, service.client, tg._channel_handle(channel_id), channel_id, message_id)
    try:
        return await serve_playback(request, fetch)
    except HTTPException:
        raise
    except errors.UnauthorizedError:
        if tg.service is service:
            await tg._demote_session()
        raise api_error(503, 'telegram_unauthorized', 'telegram not authorized') from None
    except (errors.ChannelPrivateError, errors.ChannelInvalidError, errors.MessageIdInvalidError, ValueError):
        raise HTTPException(404, 'telegram attachment unavailable') from None
    except (TimeoutError, errors.TimedOutError):
        raise HTTPException(504, 'playback timeout') from None
    except Exception:
        # Telethon's iterator can also raise private non-RPC errors (e.g. CDN
        # redirects). Never expose Telegram diagnostics or retry a full download.
        raise HTTPException(502, 'telegram download failed') from None
