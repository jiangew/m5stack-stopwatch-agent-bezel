import argparse
import json
from pathlib import Path
import tempfile
import unittest

from notifications.adapters import opencode_collector as oc
from notifications.adapters.runtime import Publisher, RouteStore


def event(kind, session='ses_1', event_id=None, **data):
    """Synthetic OpenCode event. Field names follow the observed 2.4.5 envelope."""
    return {'id': event_id or 'evt_' + kind, 'type': kind, 'data': dict(sessionID=session, **data)}


def line(item):
    return 'data: ' + json.dumps(item) + '\n'


class DecodeTests(unittest.TestCase):
    def test_lifecycle_events_map_to_bridge_actions(self):
        self.assertEqual(oc.decode(event('session.execution.started')),
                         ('started', 'ses_1', 'evt_session.execution.started', ''))
        for kind, expected in (('succeeded', ('done', 'Turn completed')),
                               ('failed', ('failed', 'Turn failed')),
                               ('interrupted', ('failed', 'Turn interrupted'))):
            name = 'session.execution.' + kind
            self.assertEqual(oc.decode(event(name)),
                             (expected[0], 'ses_1', 'evt_' + name, expected[1]))

    def test_permission_events_use_the_request_id_when_present(self):
        # Synthetic only: permission.asked/replied have not been observed live.
        self.assertEqual(oc.decode(event('permission.asked', id='perm_1')),
                         ('attention', 'ses_1', 'perm_1', ''))
        self.assertEqual(oc.decode(event('permission.replied', id='perm_1')),
                         ('resolved', 'ses_1', 'perm_1', ''))
        self.assertEqual(oc.decode(event('permission.asked'))[2], 'evt_permission.asked')

    def test_unrelated_events_carry_no_state(self):
        self.assertIsNone(oc.decode({'id': 'x', 'type': 'server.connected', 'data': {}}))
        self.assertIsNone(oc.decode(event('session.tool.called', input={'command': 'ls'})))

    def test_malformed_envelopes_fail_closed(self):
        bad = [None, [], {'type': 5}, {'type': 'session.execution.succeeded'},
               {'type': 'session.execution.succeeded', 'id': 'e'},
               dict(event('session.execution.succeeded'), data=[]),
               dict(event('session.execution.succeeded'), data={'sessionID': 7}),
               dict(event('session.execution.succeeded'), id='')]
        for item in bad:
            with self.subTest(item=item), self.assertRaises(oc.UnsupportedContract):
                oc.decode(item)


class ObserverTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='stopwatch-opencode-')
        self.addCleanup(self.temp.cleanup)
        self.directory = Path(self.temp.name).resolve() / 'bridge'
        self.clock = 1000
        self.publisher = Publisher(self.directory, now=lambda: self.clock)
        self.titles = {'ses_1': 'Fix login bug'}
        self.observer = oc.OpenCodeObserver(self.publisher, lambda sid: (self.titles.get(sid), None))

    def published(self):
        # Inbox file names are random UUIDs; order by the bridge's own timestamps.
        return sorted((json.loads(path.read_text())
                       for path in (self.directory / 'inbox').glob('*.json')),
                      key=lambda item: (item['createdAt'], item['requestId']))

    def test_completion_publishes_once_with_stable_identity_and_activation_route(self):
        self.observer.observe(event('session.execution.started'))
        self.observer.observe(event('session.execution.succeeded'))
        (item,) = self.published()
        self.assertEqual((item['source'], item['sessionId'], item['runId'], item['requestId'], item['kind']),
                         ('opencode', 'ses_1', 'evt_session.execution.started', 'turn-complete', 'done'))
        self.assertEqual((item['title'], item['detail'], item['state'], item['canDecide']),
                         ('Fix login bug', 'Turn completed', 'pending', False))
        command, status = RouteStore(self.directory).command(item)
        self.assertEqual((command, status),
                         (['open', '-b', 'ai.opencode.desktop'], 'application-activation-requested'))

    def test_completion_without_observed_start_never_invents_a_run(self):
        self.observer.observe(event('session.execution.failed', event_id='evt_terminal'))
        (item,) = self.published()
        self.assertEqual((item['runId'], item['kind'], item['detail']),
                         ('evt_terminal', 'failed', 'Turn failed'))

    def test_missing_title_uses_a_constant_and_title_is_bounded(self):
        self.observer.observe(event('session.execution.interrupted', session='ses_other'))
        (item,) = self.published()
        self.assertEqual((item['title'], item['detail']), ('OpenCode task', 'Turn interrupted'))
        self.titles['ses_1'] = 'x' * 200
        self.observer.observe(event('session.execution.succeeded'))
        # Both records share this test clock; select by session, not by order.
        bounded = next(item for item in self.published() if item['sessionId'] == 'ses_1')
        self.assertEqual(bounded['title'], 'x' * oc.MAX_TITLE)

    def test_project_is_the_directory_name_only(self):
        located = dict(event('session.execution.succeeded'),
                       location={'directory': '/Users/someone/work/stopwatch'})
        self.observer.observe(located)
        self.assertEqual(self.published()[0].get('project'), 'stopwatch')

    def test_project_falls_back_to_the_session_location(self):
        # Execution events carry no location; the native session metadata does.
        observer = oc.OpenCodeObserver(self.publisher, lambda sid: ('Fix login bug', 'stopwatch'))
        observer.observe(event('session.execution.succeeded'))
        (item,) = self.published()
        self.assertEqual((item['title'], item['project']), ('Fix login bug', 'stopwatch'))

    def test_attention_is_read_only_and_resolves_only_after_the_native_reply(self):
        self.observer.observe(event('permission.asked', id='perm_1'))
        (pending,) = self.published()
        self.assertEqual((pending['kind'], pending['state'], pending['canDecide'], pending['title']),
                         ('approval', 'pending', False, 'OpenCode needs input'))
        self.observer.observe(event('permission.asked', id='perm_1'))   # duplicate, no new record
        self.assertEqual(len(self.published()), 1)
        self.clock += 1000
        self.observer.observe(event('permission.replied', id='perm_1'))
        first, second = self.published()
        self.assertEqual((second['runId'], second['requestId'], second['state']),
                         (first['runId'], first['requestId'], 'resolved'))
        self.assertGreater(second['createdAt'], first['createdAt'])

    def test_reply_without_request_id_pairs_the_only_pending_request(self):
        self.observer.observe(event('permission.asked', event_id='evt_ask'))
        self.observer.observe(event('permission.replied', event_id='evt_reply'))
        self.assertEqual([item['state'] for item in self.published()], ['pending', 'resolved'])

    def test_unattributed_reply_expires_instead_of_being_guessed(self):
        self.observer.observe(event('permission.asked', id='perm_1'))
        self.observer.observe(event('permission.asked', id='perm_2'))
        self.observer.observe(event('permission.replied', event_id='evt_unknown'))
        self.assertEqual([item['state'] for item in self.published()], ['pending', 'pending'])

    def test_pending_attention_is_bounded(self):
        for index in range(oc.MAX_PENDING + 5):
            self.observer.observe(event('permission.asked', id='perm_%d' % index))
        self.assertEqual(len(self.observer.pending), oc.MAX_PENDING)

    def test_unrelated_and_malformed_events(self):
        self.observer.observe({'id': 'x', 'type': 'server.connected', 'data': {}})
        self.assertEqual(self.published(), [])
        with self.assertRaises(oc.UnsupportedContract):
            self.observer.observe({'type': 'session.execution.succeeded'})


class StreamTests(unittest.TestCase):
    def test_parser_yields_data_events_and_skips_other_lines(self):
        items = list(oc.parse_sse([b': ping\n', line(event('session.execution.succeeded')).encode(),
                                   b'id: 7\n', 'event: message\n']))
        self.assertEqual([item['type'] for item in items], ['session.execution.succeeded'])

    def test_parser_rejects_oversized_and_non_json_frames(self):
        with self.assertRaises(oc.UnsupportedContract):
            list(oc.parse_sse(['data: ' + 'x' * (oc.MAX_FRAME + 1) + '\n']))
        with self.assertRaises(oc.UnsupportedContract):
            list(oc.parse_sse(['data: {not json}\n']))

    def test_service_registration_must_be_loopback_and_never_leaks_the_password(self):
        def registration(data):
            temp = tempfile.TemporaryDirectory(prefix='stopwatch-opencode-svc-')
            self.addCleanup(temp.cleanup)
            path = Path(temp.name) / 'service.json'
            path.write_text(json.dumps(data))
            return path
        url, password = oc.load_service(registration({'url': 'http://127.0.0.1:49374/', 'password': 'secret-value'}))
        self.assertEqual((url, password), ('http://127.0.0.1:49374', 'secret-value'))
        for data in ({'url': 'https://example.com', 'password': 'secret-value'},
                     {'url': 'http://127.0.0.1:1', 'password': ''}, {'url': 5}, {}):
            with self.subTest(data=data), self.assertRaises(oc.StreamUnavailable) as caught:
                oc.load_service(registration(data))
            self.assertNotIn('secret-value', str(caught.exception))

    def test_session_lookup_unwraps_data_and_reads_only_title_and_directory(self):
        class Response:
            def __init__(self, body):
                self.body = body

            def read(self, size=-1):
                return self.body

            def __enter__(self):
                return self

            def __exit__(self, *exc):
                return False

        bodies = [
            json.dumps({'data': {'id': 'ses_1', 'title': '  Fix login bug  ', 'model': 'm',
                                 'location': {'directory': '/Users/someone/work/stopwatch'}}}).encode(),
            json.dumps({'title': 'Unwrapped', 'location': None}).encode(),
            b'not json',
        ]
        seen = []

        def urlopen(request, timeout):
            seen.append((request.full_url, dict(request.header_items())))
            return Response(bodies.pop(0))

        original = oc.urllib.request.urlopen
        oc.urllib.request.urlopen = urlopen
        try:
            self.assertEqual(oc.fetch_session('http://127.0.0.1:1', 'secret-value', 'ses_1'),
                             ('Fix login bug', 'stopwatch'))
            self.assertEqual(oc.fetch_session('http://127.0.0.1:1', 'secret-value', 'ses_1'),
                             ('Unwrapped', None))
            self.assertEqual(oc.fetch_session('http://127.0.0.1:1', 'secret-value', 'ses_1'), (None, None))
        finally:
            oc.urllib.request.urlopen = original
        self.assertEqual(len(seen), 3)
        self.assertTrue(seen[0][0].endswith('/api/session/ses_1'))
        self.assertEqual(seen[0][1]['Accept'], 'application/json')
        self.assertTrue(seen[0][1]['Authorization'].startswith('Basic '))

    def test_stream_request_filters_types_with_repeated_parameters(self):
        seen = {}

        def urlopen(request, timeout):
            seen['url'] = request.full_url
            seen['headers'] = dict(request.header_items())

        original = oc.urllib.request.urlopen
        oc.urllib.request.urlopen = urlopen
        try:
            oc.open_stream('http://127.0.0.1:49374', 'secret-value')
        finally:
            oc.urllib.request.urlopen = original
        self.assertEqual(seen['url'].count('types='), len(oc.EVENT_TYPES))
        self.assertIn('types=session.execution.succeeded', seen['url'])
        self.assertNotIn('session.tool', seen['url'])
        self.assertTrue(seen['headers']['Authorization'].startswith('Basic '))


class RunTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='stopwatch-opencode-run-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        (self.root / 'service.json').write_text(json.dumps(
            {'url': 'http://127.0.0.1:1', 'password': 'secret-value'}))
        self.args = argparse.Namespace(directory=str(self.root / 'bridge'),
                                       service=str(self.root / 'service.json'))

    def inbox(self):
        return sorted((json.loads(path.read_text())
                       for path in (self.root / 'bridge' / 'inbox').glob('*.json')),
                      key=lambda item: (item['createdAt'], item['requestId']))

    def test_reconnects_without_fabricating_then_fails_closed_on_the_contract(self):
        class Response:
            def __init__(self, items):
                self.items = items

            def __enter__(self):
                return self.items

            def __exit__(self, *exc):
                return False

        def disconnected():
            yield line(event('session.execution.started'))
            yield line(event('session.execution.succeeded'))
            raise OSError('stream closed')

        opens, sleeps = [], []

        def opener(url, password):
            opens.append(url)
            # A start that happened while offline must not be replayed or invented.
            if len(opens) == 1:
                return Response(disconnected())
            if len(opens) == 2:
                return Response(iter([line(event('session.execution.failed', event_id='evt_after'))]))
            return Response(iter(['data: {"type":"session.execution.succeeded"}\n']))

        code = oc.run(self.args, sleep=sleeps.append, opener=opener,
                      session_fetcher=lambda *a: ('Title', None))
        self.assertEqual(code, 1)
        # Only the dropped stream sleeps before reconnecting; a cleanly ended one does not.
        self.assertEqual((len(opens), sleeps), (3, [1.0]))
        self.assertEqual([(item['runId'], item['kind']) for item in self.inbox()],
                         [('evt_session.execution.started', 'done'), ('evt_after', 'failed')])

    def test_missing_service_registration_stops_cleanly(self):
        self.args.service = str(self.root / 'missing.json')
        self.assertEqual(oc.main(['--directory', self.args.directory, '--service', self.args.service]), 1)


if __name__ == '__main__':
    unittest.main()
