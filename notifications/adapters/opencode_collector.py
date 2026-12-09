"""Read-only OpenCode task notifications from the background service event stream.

Subscribes to the OpenCode server's ``/api/event`` stream with a type filter and
maps execution lifecycle and permission events onto the private bridge. The watch
never decides a native permission: ``canDecide`` is always false. The stream is
volatile by contract, so nothing missed while disconnected is replayed or inferred.
"""
import argparse
import base64
import json
from pathlib import Path
import sys
import time
import urllib.parse
import urllib.request

if __package__ in (None, ''):
    sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from notifications.adapters.runtime import Publisher

SOURCE = 'opencode'
DEFAULT_SERVICE = Path.home() / '.local/state/opencode/service.json'
LOOPBACK = ('http://127.0.0.1:', 'http://localhost:', 'http://[::1]:')
# Observed on OpenCode 2.4.5: the execution lifecycle replaces the documented
# session.idle, which the service did not emit when a session went idle.
EVENT_TYPES = ('session.execution.started', 'session.execution.succeeded',
               'session.execution.failed', 'session.execution.interrupted',
               'permission.asked', 'permission.replied')
TERMINAL = {'session.execution.succeeded': ('done', 'Turn completed'),
            'session.execution.failed': ('failed', 'Turn failed'),
            'session.execution.interrupted': ('failed', 'Turn interrupted')}
MAX_FRAME = 65536
MAX_ID = 256
MAX_TITLE = 48
MAX_PENDING = 64


class UnsupportedContract(ValueError):
    """The native event does not match the pinned envelope; fail closed."""


class StreamUnavailable(OSError):
    """The event stream could not be read; reconnect without fabricating."""


def load_service(path):
    """Return ``(url, password)`` for the local background service.

    The password stays in memory. A non-loopback address is refused so the
    credential is never sent anywhere but this machine.
    """
    try:
        data = json.loads(Path(path).read_text())
        url, password = data['url'], data['password']
    except (OSError, ValueError, KeyError, TypeError):
        raise StreamUnavailable('OpenCode service registration unavailable') from None
    if (not isinstance(url, str) or not url.startswith(LOOPBACK)
            or not isinstance(password, str) or not password):
        raise StreamUnavailable('OpenCode service registration invalid')
    return url.rstrip('/'), password


def _authorization(password):
    return 'Basic ' + base64.b64encode(('opencode:' + password).encode()).decode()


def _headers(password):
    return {'Authorization': _authorization(password), 'Accept': 'text/event-stream'}


def open_stream(url, password, types=EVENT_TYPES, timeout=120):
    """Open the filtered event stream. Arrays are repeated ``types=`` parameters."""
    query = '&'.join('types=' + urllib.parse.quote(name) for name in types)
    request = urllib.request.Request(url + '/api/event?' + query, headers=_headers(password))
    return urllib.request.urlopen(request, timeout=timeout)


def parse_sse(lines):
    """Yield JSON objects from ``data:`` lines; ignore comments and other fields."""
    for raw in lines:
        line = (raw.decode('utf-8', 'replace') if isinstance(raw, bytes) else raw).rstrip('\r\n')
        if len(line) > MAX_FRAME:
            raise UnsupportedContract('event frame too large')
        if not line.startswith('data:'):
            continue
        try:
            yield json.loads(line[5:].strip())
        except ValueError:
            raise UnsupportedContract('event frame is not JSON') from None


def decode(event):
    """Return ``(action, session id, native id, detail)``, or ``None`` when the
    event carries no state.

    ``action`` is ``started``, ``done``, ``failed``, ``attention`` or ``resolved``.
    ``native id`` is the execution or permission identity used on the bridge.
    """
    if not isinstance(event, dict) or not isinstance(event.get('type'), str):
        raise UnsupportedContract('invalid event envelope')
    kind = event['type']
    if kind == 'server.connected' or kind not in EVENT_TYPES:
        return None
    event_id = event.get('id')
    if not isinstance(event_id, str) or not event_id or len(event_id) > MAX_ID:
        raise UnsupportedContract('event has no id')
    data = event.get('data')
    if not isinstance(data, dict):
        raise UnsupportedContract('event has no data object')
    session = data.get('sessionID')
    if not isinstance(session, str) or not session or len(session) > MAX_ID:
        raise UnsupportedContract('event has no session id')
    if kind in TERMINAL:
        action, detail = TERMINAL[kind]
        return action, session, event_id, detail
    if kind == 'session.execution.started':
        return 'started', session, event_id, ''
    # permission.asked / permission.replied. The permission request id has not
    # been observed live; fall back to the event id and let the observer pair
    # a reply with the only pending request of that session.
    request = data.get('id')
    if not (isinstance(request, str) and request) or len(request) > MAX_ID:
        request = event_id
    return ('attention' if kind == 'permission.asked' else 'resolved'), session, request, ''


def _directory_name(directory):
    """Last path component of a native directory, or ``None``; never message content."""
    if not isinstance(directory, str) or not directory:
        return None
    name = directory.rstrip('/').rpartition('/')[2]
    return name.encode('utf-8')[:64].decode('utf-8', 'ignore') or None


def _project(event):
    """Directory name of the event location, or ``None``."""
    location = event.get('location')
    return _directory_name(location.get('directory') if isinstance(location, dict) else None)


def fetch_session(url, password, session_id, timeout=5):
    """Return ``(title, project)`` from native session metadata.

    Each is ``None`` when unavailable. Only the title and the directory name are
    read; message content is never requested. The service wraps the session in a
    ``data`` object (observed on 2.4.5); an unwrapped object is accepted too.
    """
    request = urllib.request.Request(
        url + '/api/session/' + urllib.parse.quote(session_id, safe=''),
        headers={'Authorization': _authorization(password), 'Accept': 'application/json'})
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            payload = json.loads(response.read(MAX_FRAME + 1).decode('utf-8'))
    except (OSError, ValueError):
        return None, None
    if isinstance(payload, dict) and isinstance(payload.get('data'), dict):
        payload = payload['data']
    if not isinstance(payload, dict):
        return None, None
    title = payload.get('title')
    if not isinstance(title, str) or not title.strip():
        title = None
    location = payload.get('location')
    project = _directory_name(location.get('directory') if isinstance(location, dict) else None)
    return (title.strip()[:MAX_TITLE] if title else None), project


class OpenCodeObserver:
    def __init__(self, publisher, session_info=None):
        self.publisher = publisher
        # (title, project) from native session metadata; (None, None) when unavailable.
        self.session_info = session_info or (lambda session_id: (None, None))
        self.runs = {}      # session id -> execution.started event id
        self.pending = {}   # (session id, request id) -> published read-only attention

    def observe(self, event):
        decoded = decode(event)
        if decoded is None:
            return
        action, session, native, detail = decoded
        project = _project(event)
        if action == 'started':
            self.runs[session] = native
        elif action in ('done', 'failed'):
            # A start missed while offline is not invented: the terminal event id stands in.
            run = self.runs.pop(session, native)
            # Execution events carry no location; the session metadata supplies the project.
            title, session_project = self.session_info(session)
            # Bounded here as well as in fetch_session, whatever supplies the title.
            title = (title or 'OpenCode task')[:MAX_TITLE]
            self.publisher.publish(SOURCE, session, run, 'turn-complete', action, title, detail,
                                   project=project or session_project)
        elif action == 'attention':
            key = (session, native)
            if key in self.pending or len(self.pending) >= MAX_PENDING:
                return
            self.pending[key] = self.publisher.publish(
                SOURCE, session, native, native, 'approval', 'OpenCode needs input',
                'Open on Mac: permission requested', project=project)
        else:
            key = (session, native)
            if key not in self.pending:
                candidates = [item for item in self.pending if item[0] == session]
                if len(candidates) != 1:
                    return  # cannot attribute the reply; its lease expires on its own
                key = candidates[0]
            published = self.pending.pop(key)
            # Resolved only after the native reply; the same immutable scope.
            self.publisher.publish(SOURCE, session, published['runId'], published['requestId'], 'approval',
                                   published['title'], published['detail'], state='resolved',
                                   project=published.get('project'))


def run(args, sleep=time.sleep, opener=open_stream, session_fetcher=fetch_session):
    url, password = load_service(args.service)
    observer = OpenCodeObserver(
        Publisher(args.directory), lambda session_id: session_fetcher(url, password, session_id))
    backoff = 1.0
    while True:
        try:
            with opener(url, password) as response:
                backoff = 1.0
                for event in parse_sse(response):
                    observer.observe(event)
        except UnsupportedContract:
            print('OpenCode adapter stopped: unsupported native event contract', file=sys.stderr)
            return 1
        except (OSError, ValueError):
            # Volatile stream: reconnect and continue. Nothing missed is replayed or inferred.
            sleep(backoff)
            backoff = min(backoff * 2, 30.0)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--directory', required=True, help='private notification directory')
    parser.add_argument('--service', default=str(DEFAULT_SERVICE), help='background service registration file')
    args = parser.parse_args(argv)
    try:
        return run(args)
    except StreamUnavailable as error:
        print('OpenCode adapter stopped: {}'.format(error), file=sys.stderr)
        return 1


if __name__ == '__main__':
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(0)
