"""Loopback only. uv run --no-project python ios/scripts/debug_samples.py [--offline]

Use an isolated Simulator build (PRODUCT_BUNDLE_IDENTIFIER=com.reorx.condenser.samples).
Launch with CONDENSER_DEBUG_SERVER=http://127.0.0.1:18792 and CONDENSER_DEBUG_TOKEN=samples
(prefix both with SIMCTL_CHILD_ for simctl). Use tab/timeline or tab/saved for writes.
For a cold offline start use --offline with a fresh container. Ctrl+C drops all writes.
"""

import argparse
import json
from copy import deepcopy
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from urllib.parse import parse_qsl, unquote, urlsplit

IOS = Path(__file__).resolve().parents[1]
FIXTURES = IOS / 'CondenserKit/Tests/CondenserKitTests/Fixtures'
POSTER = IOS / 'Condenser/Assets.xcassets/AppIcon.appiconset/AppIcon.png'


def fixture(name):
    return json.loads((FIXTURES / f'{name}.json').read_text())


def samples():
    tweets = fixture('timeline_page_x')['items']
    album = fixture('timeline_page_tg')['items'][1]
    file = deepcopy(album)
    file['key'] = 'tg:1283701973:18262'
    file['telegram'].update(
        id=18262,
        text='阅读清单.pdf',
        is_album=False,
        grouped_id=None,
        media_items=[dict(message_id=18262, media_type='document', has_media=True)],
    )
    photo = tweets[1]
    photo.update(note='保留这张照片，稍后再读。', is_saved=False)
    seeds = [
        tweets[3],
        photo,
        album,
        file,
        fixture('timeline_page_rss')['items'][1],
        fixture('timeline_page_hn')['items'][0],
        fixture('x_article')['list'],
    ]
    for index in range(300):
        row = deepcopy(seeds[index % len(seeds)])
        row.update(is_read=False, is_saved=False)
        if index >= len(seeds):
            row['note'] = None
            source = row['source']
            body = row[source]
            number = 800000 + index * 10
            if source == 'telegram':
                for offset, media in enumerate(body['media_items']):
                    media['message_id'] = number + offset
                body['id'] = number
                row['key'] = f'tg:{body["channel_id"]}:{number}'
            else:
                body['id'] = str(number) if source == 'x' else number
                row['key'] = f'{source}:{number}'
        yield row


class Samples:
    def __init__(self):
        self.items = {row['key']: row for row in samples()}
        self.sources = [
            fixture('sources')[0],
            *fixture('sources_rss'),
            dict(source='x', subscriptions=[dict(channel_id='foryou', name='For You', enabled=True, unread=2)]),
        ]

    def get(self, path, query):
        if path == '/api/sources':
            return self.sources
        if path == '/api/timeline':
            rows = [
                r
                for r in self.items.values()
                if query.get('source', r['source']) == r['source']
                and ('channel_id' not in query or r['key'].startswith(f'tg:{query["channel_id"]}:'))
                and not (query.get('unread_only') == 'true' and r['is_read'])
            ]
            start = int(query.get('cursor') or 0)
            end = start + int(query.get('limit', 30))
            return dict(
                items=rows[start:end],
                head_cursor='0',
                end_cursor=str(end),
                next_cursor=str(end) if end < len(rows) else None,
            )
        if path == '/api/timeline/new/count':
            return {'count': 0}
        if path == '/api/records':
            return [r for r in self.items.values() if r['is_saved'] or r.get('note')]
        if path == '/api/app/meta':
            return dict(schema_version=21, backfill_days=7, forward_channel='@samples')
        number = path.split('/')[-1]
        if path.startswith('/api/rss/entries/'):
            item = deepcopy(self.items['rss:' + number])
            item['rss']['content'] = '<h2>Building without predicting</h2>' + fixture('rss_article')['rss']['content']
            return item
        if path.startswith('/api/x/tweets/'):
            item = deepcopy(self.items['x:' + number])
            if item['x'].get('article'):
                item['x']['article'] = fixture('x_article')['detail']['x']['article']
            return item
        raise KeyError(path)

    def write(self, method, path, body):
        if method == 'POST' and path == '/api/read':
            for key in body['keys']:
                self.items[key]['is_read'] = True
            return
        if method == 'POST':
            item = self.items[body['key']]
            if path == '/api/records':
                item['is_saved'] = True
                return
            if path == '/api/note':
                item['note'] = body['note']
                return
            if path == '/api/feedback':
                item.update(feedback=body['verdict'], feedback_reason=body.get('reason'))
                return
        if method == 'DELETE':
            prefix, key = path.rsplit('/', 1)
            if prefix == '/api/records':
                self.items[key]['is_saved'] = False
                return
            if prefix == '/api/feedback':
                self.items[key].update(feedback=None, feedback_reason=None)
                return
        raise KeyError(path)  # Includes /api/forward. No upstream transport.


class Handler(BaseHTTPRequestHandler):
    def handle_request(self):
        if self.server.offline:
            self.close_connection = True
            return
        if self.headers.get('Authorization') != 'Bearer samples':
            return self.send_error(403)
        url = urlsplit(self.path)
        path = unquote(url.path)
        data = self.server.samples
        mime = 'application/json'
        try:
            if self.command == 'GET':
                if path.startswith(('/api/media/', '/api/preview/image', '/api/x/avatar/', '/api/channels/')):
                    raw = POSTER.read_bytes()
                    mime = 'image/png'
                else:
                    raw = json.dumps(data.get(path, dict(parse_qsl(url.query)))).encode()
            else:
                body = self.rfile.read(int(self.headers.get('Content-Length', 0)))
                data.write(self.command, path, json.loads(body or b'{}'))
                raw = b'{}'
        except (KeyError, ValueError, TypeError):
            return self.send_error(404)
        self.send_response(200)
        self.send_header('Content-Type', mime)
        self.send_header('Content-Length', str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    do_GET = do_POST = do_DELETE = handle_request


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--offline', action='store_true')
    args = parser.parse_args()
    with HTTPServer(('127.0.0.1', 18792), Handler) as server:
        server.samples = Samples()
        server.offline = args.offline
        print('READY http://127.0.0.1:18792', flush=True)
        server.serve_forever()
