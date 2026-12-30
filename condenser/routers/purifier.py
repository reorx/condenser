"""The Purifier's endpoints (plan 2026-09-07 §1-2): ``/p`` documents, ``/pa`` assets,
and the ticket exchange under ``/api/purifier``.

Auth is the odd one out here. ``/p`` and ``/pa`` are opened by a browser navigation
and by ``<img>`` / ``<link>`` requests, which carry no Bearer header — so they accept
only the reader cookie (minted from a short-lived ticket the iOS app fetched with its
device token; both name the device, and the device must still exist) or the app
session cookie, and a failure is a small HTML page, not JSON. Each handler is one
broad-catch boundary: the module raises typed errors, this file maps them to
400 / 401 / 415 / 502 pages that always carry the original link.
"""

import logging
from typing import Literal

import httpx
from fastapi import APIRouter, Depends, Request, Response
from fastapi.responses import HTMLResponse, PlainTextResponse, RedirectResponse

from .. import db, purifier, purifier_html, purifier_x
from ..auth import READER_COOKIE_MAX_AGE, READER_COOKIE_NAME, READER_LANG_COOKIE, reader_authenticated, require_device
from ..config import Settings, get_settings
from ..crypto import PURIFIER_TICKET_MAX_AGE, read_purifier_ticket, sign_purifier_ticket, sign_reader_cookie
from ..i18n import preferred_language, reader_language, t

logger = logging.getLogger(__name__)


async def _reader_locale(request: Request):
    lang = preferred_language(request.cookies.get(READER_LANG_COOKIE), request.headers.get('accept-language', ''))
    token = reader_language.set(lang)
    try:
        yield
    finally:
        reader_language.reset(token)


_VARY = {'Vary': 'Cookie, Accept-Language'}
router = APIRouter(tags=['purifier'], dependencies=[Depends(_reader_locale)])
api_router = APIRouter(prefix='/api/purifier', tags=['purifier'])

# Injection seams (tests replace these; production never does).
_fetch_page = purifier.fetch_page
_fetch_puremd = purifier.fetch_puremd
_fetch_x = purifier_x.fetch_conversation

# Only sent when scripts are allowed to survive: they may run, but not talk back.
_ALLOW_JS_CSP = (
    "default-src * data: blob: 'unsafe-inline' 'unsafe-eval'; "
    "connect-src 'none'; frame-src 'none'; form-action 'self'; base-uri 'self'"
)
# Every /pa response, whatever the type. ``image/*`` admits ``image/svg+xml``, and an
# SVG opened top-level (a shared ``/pa/…/x.svg`` link) is a document that runs its
# ``<script>`` on our origin — ``sandbox`` gives it an opaque origin and no script
# (review 2026-09-07 #2). Shared with the preview image proxy.
ASSET_HEADERS = {
    'Content-Security-Policy': "sandbox; script-src 'none'",
    'X-Content-Type-Options': 'nosniff',
}


@api_router.get('/ticket')
def purifier_ticket(
    lang: Literal['zh', 'en'] = 'zh',
    device: db.Device = Depends(require_device),
    settings: Settings = Depends(get_settings),
) -> dict:
    """A 5-minute ticket the client appends as ``_pt=`` to its first /p URL. Bound to
    the device that asked; device Bearer only (a web session has no device)."""
    return {
        'ticket': sign_purifier_ticket(settings.condenser_secret_key, device.id, lang),
        'ttl': PURIFIER_TICKET_MAX_AGE,
    }


def _raw_path(request: Request) -> str:
    raw = request.scope.get('raw_path')
    return raw.decode('utf-8', errors='replace') if raw else request.url.path


def _own_hosts(request: Request) -> set[str]:
    return {request.url.netloc.lower(), (request.url.hostname or '').lower()}


def _own_origin(request: Request) -> str:
    return f'{request.url.scheme}://{request.url.netloc}'


def _is_https(request: Request) -> bool:
    return request.url.scheme == 'https' or request.headers.get('x-forwarded-proto', '').lower() == 'https'


def _target(request: Request, prefix: str) -> purifier.Target:
    host, path = purifier.split_raw_path(_raw_path(request), prefix)
    return purifier.parse_target(host, path, request.url.query, own_hosts=_own_hosts(request))


def _bad_target(request: Request, exc: Exception) -> HTMLResponse:
    guess = 'https://' + _raw_path(request).split('/', 2)[-1]
    return HTMLResponse(
        purifier_html.error_page(t('reader.badTarget'), str(exc), guess), status_code=400, headers=_VARY
    )


@router.get('/p/{host}/{path:path}')
@router.get('/p/{host}')
async def purified_document(request: Request, host: str, settings: Settings = Depends(get_settings)):
    try:
        target = _target(request, '/p/')
    except purifier.BadTargetError as exc:
        return _bad_target(request, exc)

    if target.ticket:
        ticket = read_purifier_ticket(settings.condenser_secret_key, target.ticket)
        if ticket and db.get_device(ticket[0]) is not None:
            return _exchange_ticket(request, settings, *ticket)
    if not reader_authenticated(request, settings):
        return HTMLResponse(purifier_html.unauthorized_page(target.url), status_code=401, headers=_VARY)

    passthrough = purifier.passthrough_url(target, settings)
    if passthrough is not None:
        return RedirectResponse(passthrough, status_code=302, headers=_VARY)
    # An X status has no whole page to offer: the error page's "full page" link would
    # just render the same conversation again.
    full_page_url = None if purifier.x_status_id(target) else target.own_path('p', '_mode=proxy')
    try:
        result = await purifier.render_document(
            target,
            settings,
            own_origin=_own_origin(request),
            fetch_page=_fetch_page,
            fetch_puremd=_fetch_puremd,
            fetch_x=_fetch_x,
        )
    except (purifier.PurifierError, httpx.HTTPError) as exc:
        # The page names the kind of failure; the exception behind it is only logged.
        logger.info('purifier failed %s: %r', target.url, exc.__cause__ or exc)
        page = purifier_html.error_page(t('reader.fetchFailed'), purifier.failure_reason(exc), target.url, full_page_url)
        return HTMLResponse(page, status_code=502, headers=_VARY)
    logger.info('purifier %s %s', result.mode, target.url)
    headers = {**_VARY, 'Cache-Control': 'private, max-age=60'}
    if settings.condenser_purifier_allow_js:
        headers['Content-Security-Policy'] = _ALLOW_JS_CSP
    return HTMLResponse(result.html, headers=headers)


def _exchange_ticket(request: Request, settings: Settings, device_id: int, lang: str) -> RedirectResponse:
    """A valid ticket → the reader cookie for its device + a 302 to the same URL minus ``_pt`` only."""
    query, _ = purifier.strip_params(request.url.query, ('_pt',))
    location = _raw_path(request) + (f'?{query}' if query else '')
    response = RedirectResponse(location, status_code=302, headers=_VARY)
    for name, value in (
        (READER_COOKIE_NAME, sign_reader_cookie(settings.condenser_secret_key, device_id)),
        (READER_LANG_COOKIE, lang),
    ):
        response.set_cookie(
            name,
            value,
            max_age=READER_COOKIE_MAX_AGE,
            httponly=True,
            samesite='lax',
            secure=_is_https(request),
            path='/',
        )
    return response


@router.get('/pa/{host}/{path:path}')
async def purified_asset(request: Request, host: str, settings: Settings = Depends(get_settings)):
    try:
        target = _target(request, '/pa/')
    except purifier.BadTargetError as exc:
        return PlainTextResponse(str(exc), status_code=400, headers=_VARY)
    if not reader_authenticated(request, settings):
        return HTMLResponse(purifier_html.unauthorized_page(target.url), status_code=401, headers=_VARY)
    try:
        asset = await purifier.render_asset(target, settings, own_origin=_own_origin(request), fetch_page=_fetch_page)
    except purifier.UnsupportedAssetError as exc:
        return PlainTextResponse(str(exc), status_code=415, headers=_VARY)
    except (purifier.PurifierError, httpx.HTTPError) as exc:
        logger.info('purifier asset failed %s: %r', target.url, exc.__cause__ or exc)
        reason = purifier.failure_reason(exc)
        return PlainTextResponse(t('reader.assetError', reason=reason), status_code=502, headers=_VARY)
    return Response(
        content=asset.body,
        media_type=asset.content_type,
        headers={
            'Cache-Control': f'private, max-age={settings.condenser_purifier_asset_cache_seconds}',
            **ASSET_HEADERS,
        },
    )
