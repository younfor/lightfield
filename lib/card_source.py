"""Identify the issuing SuperA terminal at presentation time, without reading chat."""
import hashlib
import json
import os
from pathlib import Path
import subprocess


def _terminal_source(terminals, parents, issued_at):
    # Never match on cwd, title, the foreground app, or recency. HC_TERMINAL_ID
    # may be inherited from a different shell, so require a live ancestor too.
    for pid in parents:
        matches = [t for t in terminals if t.get('state') == 'live'
                   and 0 < (t.get('created_ms') or 0) <= issued_at
                   and pid in (t.get('pid'), (t.get('foreground') or {}).get('pid'))]
        if matches:
            if len(matches) != 1:
                return None
            t = matches[0]
            labels = t.get('labels') or {}
            if labels.get('supera.owner') != 'native' or not t.get('address'):
                return None
            source = dict(id=t['address'], createdAt=t['created_ms'])
            title = labels.get('supera.manualTitle') or labels.get('supera.title') or t.get('name')
            if isinstance(title, str) and title.strip():
                source['title'] = title.strip()[:80]
            return source
    return None


def from_terminal(parents, issued_at):
    """Support SuperA releases without /api/skydive/source, even in stripped shells."""
    home = Path.home()
    hc = home / 'Applications/SuperA.app/Contents/Helpers/Herdr Core.app/Contents/MacOS/herdr-core'
    if not hc.is_file():
        hc = home / '.local/bin/hc'
    env = os.environ.copy()
    if env.get('HC_SESSION') != 'supera':
        root = Path(env.get('SUPERA_HOME') or home / '.local/state/supera').resolve()
        suffix = hashlib.sha256(os.fsencode(root)).hexdigest()[:12]
        runtime = Path('/tmp') / f'supera-{os.getuid()}-{suffix}'
        socket = runtime / 'herdr-core/supera.sock'
        if not socket.is_socket() or socket.stat().st_uid != os.getuid():
            return None
        env.update(HC_SESSION='supera', HC_SOCKET=str(socket), XDG_RUNTIME_DIR=str(runtime),
                   XDG_CONFIG_HOME=str(root / 'config'), XDG_STATE_HOME=str(root / 'state'))
    # hc ls omits creation time and PIDs. Request terminal metadata once,
    # in the same native namespace used by SuperA. Do not retain the rows.
    requests = [
        dict(jsonrpc='2.0', id=1, method='hello', params=dict(generation=1, framed=False)),
        dict(jsonrpc='2.0', id=2, method='terminal.list', params={'labels': {'supera.owner': 'native'}}),
    ]
    rows = subprocess.check_output([str(hc), 'connect'], env=env, timeout=0.8,
                                   input=b''.join(json.dumps(r).encode() + b'\n' for r in requests),
                                   stderr=subprocess.DEVNULL)
    for row in rows.splitlines():
        reply = json.loads(row)
        if reply.get('id') == 2:
            terminals = (reply.get('result') or {}).get('terminals', [])
            return _terminal_source(terminals, parents, issued_at)
    return None
