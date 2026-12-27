"""uv run --no-project python ios/scripts/test_debug_samples.py"""

import unittest

from debug_samples import Samples


class DebugSamplesTests(unittest.TestCase):
    def test_media_and_long_article(self):
        data = Samples()
        items = data.items
        tweet = items['x:2080466972039622848']['x']
        self.assertEqual(tweet['media'][0]['type'], 'video')
        self.assertEqual(tweet['quote']['media'][0]['type'], 'video')
        self.assertEqual(items['x:2080526422410752155']['x']['media'][0]['type'], 'photo')
        self.assertGreater(len(items['tg:1283701973:18249']['telegram']['media_items']), 1)
        self.assertEqual(items['tg:1283701973:18262']['telegram']['media_items'][0]['media_type'], 'document')
        self.assertIn('<h2>', data.get('/api/rss/entries/37', {})['rss']['content'])

    def test_note_only_round_trip_and_no_publication(self):
        data = Samples()
        (note,) = data.get('/api/records', {})
        self.assertTrue(note['note'])
        self.assertFalse(note['is_saved'])
        data.write('POST', '/api/records', {'key': note['key']})
        self.assertTrue(note['is_saved'])
        data.write('DELETE', '/api/records/' + note['key'], {})
        self.assertEqual(data.get('/api/records', {}), [note])
        with self.assertRaises(KeyError):
            data.write('POST', '/api/forward', {'key': note['key']})

    def test_repeatable_mixed_pages(self):
        data = Samples()
        keys = []
        cursor = ''
        for _ in range(10):
            page = data.get('/api/timeline', {'cursor': cursor})
            keys.extend(row['key'] for row in page['items'])
            cursor = page['next_cursor']
        self.assertIsNone(cursor)
        self.assertEqual(len(set(keys)), 300)
        self.assertEqual(keys, list(Samples().items))


if __name__ == '__main__':
    unittest.main()
