"""Resolve a card issuer from client hints, without opening transcripts or reading argv."""
import json
import os
import re
import subprocess
import sys
from urllib.parse import urlsplit

UUID = r'[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}'
LOCAL = r'local_[A-Za-z0-9-]{1,64}'
CODEX = 'codex://threads/'
CLAUDE = 'claude://code/continue?session='
CHAT = 'claude://claude.ai/chat/'
CLIENTS = {'codex': 'codex', 'claude': 'claude', 'claude.exe': 'claude', 'agy': 'antigravity'}
TERMS = {'Apple_Terminal': 'Terminal', 'iTerm.app': 'iTerm2'}


def validate_link(link):
    if any(link.startswith(prefix) and re.fullmatch(pattern, link[len(prefix):])
           for prefix, pattern in ((CODEX, UUID), (CHAT, UUID), (CLAUDE, LOCAL))):
        return link
    if (len(link.encode()) <= 2048 and link.startswith('https://')
            and not re.search(r'[\s\\\x00-\x1f\x7f]', link)):
        parsed = urlsplit(link)
        if parsed.hostname and parsed.username is None and parsed.port != 0:
            return link
    raise ValueError('invalid source URL')


def process(pid):
    # Same ps call as the SuperA parent walk. No command arguments, environment or title.
    row = subprocess.check_output(['/bin/ps', '-p', str(pid), '-o', 'ppid=,tty=,lstart=,comm='],
                                  stderr=subprocess.DEVNULL, timeout=.15, text=True,
                                  env={'LC_ALL': 'C'}).strip().split(None, 7)
    if len(row) != 8:
        raise ValueError('no process')
    return int(row[0]), dict(pid=pid, tty=row[1], started=' '.join(row[2:7]), exe=row[7])


def resolve(source, chain, explicit='', env=None):
    """Return link and native target separately. Neither is a reply address."""
    env = os.environ if env is None else env
    if explicit:
        return validate_link(explicit), {}
    if source.get('id'):
        return '', {}
    if env.get('LIGHTFIELD_SOURCE_URL'):
        return validate_link(env['LIGHTFIELD_SOURCE_URL']), {}

    # Pick the nearest agent, not inherited identifiers from a parent agent.
    agent = next((p for p in chain if os.path.basename(p['exe']) in CLIENTS
                  or '/Antigravity.app/Contents/' in p['exe']
                  or '/Claude.app/Contents/' in p['exe']), None)
    client = CLIENTS.get(os.path.basename(agent['exe'])) if agent else None
    if agent and not client:
        client = 'antigravity' if '/Antigravity.app/' in agent['exe'] else 'claude'
    if not client:
        hints = [name for name, keys in (
            ('codex', ('CODEX_THREAD_ID',)),
            ('claude', ('CLAUDE_CODE_HOST_SESSION_ID', 'CLAUDE_CODE_SESSION_ID',
                        'CLAUDE_CODE_REMOTE_SESSION_ID', 'CLAUDE_CHAT_ID')),
            ('antigravity', ('ANTIGRAVITY_CONVERSATION_ID', 'ANTIGRAVITY_ROOT_CONVERSATION_ID'))
        ) if any(env.get(k) for k in keys)]
        if len(hints) != 1:
            return '', {}
        client = hints[0]

    if agent and re.fullmatch(r'(?:/dev/)?ttys[0-9]+', agent['tty']):
        terminal = next((TERMS[k] for k in TERMS if any(
            os.path.basename(p['exe']) == TERMS[k] for p in chain)), None)
        terminal = terminal or TERMS.get(env.get('TERM_PROGRAM'))
        if terminal and not env.get('TMUX') and not env.get('STY'):
            return '', dict(kind='terminal', client=client, terminal=terminal,
                            pid=agent['pid'], tty=agent['tty'], started=agent['started'])

    if client == 'codex':
        thread = env.get('CODEX_THREAD_ID', '')
        if re.fullmatch(UUID, thread):
            return CODEX + thread, {}
    if client == 'claude':
        for key in ('CLAUDE_CODE_HOST_SESSION_ID', 'CLAUDE_CODE_SESSION_ID'):
            session = env.get(key, '')
            if re.fullmatch(LOCAL, session):
                return CLAUDE + session, {}
        chat = env.get('CLAUDE_CHAT_ID', '')
        if re.fullmatch(UUID, chat):
            return CHAT + chat, {}
        remote = env.get('CLAUDE_CODE_REMOTE_SESSION_ID', '')
        if re.fullmatch(r'(?:session_|cse_)[a-zA-Z0-9_-]{1,100}', remote):
            return 'https://claude.ai/code/' + remote, {}
        if not (env.get('CLAUDE_CODE_HOST_SESSION_ID') or env.get('CLAUDE_CODE_DESKTOP_APP_VERSION')
                or any('/Claude.app/' in p['exe'] for p in chain)):
            return '', {}
    if client == 'antigravity' and (any(os.path.basename(p['exe']) == 'agy' for p in chain)
            or env.get('ANTIGRAVITY_APP_DATA_DIR', '').rstrip('/').endswith('/antigravity-cli')):
        return '', {}
    # Do not manufacture a deep link or use a "continue most recent" action.
    session = (env.get('ANTIGRAVITY_ROOT_CONVERSATION_ID') or env.get('ANTIGRAVITY_CONVERSATION_ID')
               if client == 'antigravity' else env.get('CLAUDE_CODE_SESSION_ID'))
    return '', dict(kind='app', client=client, session=session if re.fullmatch(UUID, session or '') else '')


# Constant AppleScript, only a validated device name travels as an argument.
SCRIPTS = {
    'Terminal': '''on run argv
    set targetTTY to item 1 of argv
    tell application id "com.apple.Terminal"
        if not running then return false
        repeat with w in windows
            repeat with t in tabs of w
                if tty of t is targetTTY then
                    set selected tab of w to t
                    set miniaturized of w to false
                    set index of w to 1
                    activate
                    return true
                end if
            end repeat
        end repeat
    end tell
    return false
end run''',
    'iTerm2': '''on run argv
    set targetTTY to item 1 of argv
    tell application id "com.googlecode.iterm2"
        if not running then return false
        repeat with w in windows
            repeat with t in tabs of w
                repeat with s in sessions of t
                    if tty of s is targetTTY then
                        select w
                        select t
                        select s
                        activate
                        return true
                    end if
                end repeat
            end repeat
        end repeat
    end tell
    return false
end run''',
}


def focus_terminal(target):
    pid = target.get('pid')
    if type(pid) is not int or pid < 2 or target.get('terminal') not in SCRIPTS:
        return False
    _, live = process(pid)
    if (live['tty'] != target.get('tty') or live['started'] != target.get('started')
            or not re.fullmatch(r'(?:/dev/)?ttys[0-9]+', live['tty'])
            or CLIENTS.get(os.path.basename(live['exe'])) != target.get('client')):
        return False
    device = '/dev/' + os.path.basename(live['tty'])
    output = subprocess.check_output(['/usr/bin/osascript', '-e', SCRIPTS[target['terminal']], device],
                                     stderr=subprocess.DEVNULL, timeout=8, text=True)
    return output.strip() == 'true'


if __name__ == '__main__':
    try:
        ok = focus_terminal(json.load(sys.stdin))
    except (ValueError, OSError, subprocess.SubprocessError, TypeError, AttributeError):
        ok = False
    sys.exit(0 if ok else 1)
