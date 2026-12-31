"""Flat i18next JSON for reader pages and channel captions. Escape at the HTML boundary."""

from contextvars import ContextVar
import json
from pathlib import Path
import re

RELEASED = {'zh', 'en'}
LOCALES = Path(__file__).with_name('locales')
CATALOGS = {lang: json.loads((LOCALES / f'{lang}.json').read_text()) for lang in ('zh', 'en')}
VARIABLE = re.compile(r'\{\{\s*([\w.]+)\s*\}\}')
# A reader request spans async handlers and worker threads. Never let its
# display language affect background jobs or forwards (explicit language).
reader_language = ContextVar('reader_language', default='zh')


def released(lang: str, *required: str) -> str:
    """Keep grouped labels in one language when some English keys are missing."""
    return lang if lang in RELEASED and all(CATALOGS[lang].get(key) for key in required) else 'zh'


def preferred_language(cookie: str | None, header: str) -> str:
    if cookie in ('zh', 'en'):
        return released(cookie)
    best, weight = 'en', 0.0
    for item in header.lower().split(','):
        match = re.fullmatch(r'\s*(zh|en)(?:-[\w-]+)?\s*(?:;\s*q=(0(?:\.\d+)?|1(?:\.0+)?))?\s*', item)
        if match and (quality := float(match[2] or '1')) > weight:
            best, weight = match[1], quality
    return released(best)


def plural_key(key: str, count: int, lang: str) -> str:
    return key + ('_one' if lang == 'en' and count == 1 else '_other')


def t(key: str, lang: str | None = None, **values) -> str:
    language = released(lang if lang is not None else reader_language.get())
    for locale in (language, 'zh'):
        catalog = CATALOGS[locale]
        template = catalog.get(plural_key(key, values['count'], locale)) if 'count' in values else None
        template = template or catalog.get(key)
        if template:
            return VARIABLE.sub(lambda match: str(values[match[1]]), template)
    raise KeyError(key)
