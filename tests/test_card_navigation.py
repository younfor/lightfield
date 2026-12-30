import os
from pathlib import Path
import runpy
import unittest
from unittest.mock import Mock, patch

from lib import card_navigation as nav

THREAD = '12345678-1234-1234-1234-123456789abc'
ISSUER = {'id': 't7', 'createdAt': 19}
CLI = Path(__file__).resolve().parents[1] / 'skills/lightfield/scripts/lightfield-cli'


def row(name, tty='??'):
    return {'exe': '/usr/bin/' + name, 'pid': 23, 'started': 'Thu Dec 24 16:23:12 2026', 'tty': tty}


class CardNavigation(unittest.TestCase):
    def test_desktop_and_cloud_links(self):
        for env, expected in [
                ({'CODEX_THREAD_ID': THREAD}, 'codex://threads/' + THREAD),
                ({'CLAUDE_CODE_HOST_SESSION_ID': 'local_' + THREAD, 'CLAUDE_CODE_SESSION_ID': THREAD},
                 'claude://code/continue?session=local_' + THREAD),
                ({'CLAUDE_CHAT_ID': THREAD}, 'claude://claude.ai/chat/' + THREAD),
                ({'CLAUDE_CODE_REMOTE_SESSION_ID': 'session_12'}, 'https://claude.ai/code/session_12')]:
            with self.subTest(expected):
                self.assertEqual(nav.resolve({}, [], env=env), (expected, {}))
                self.assertEqual(nav.validate_link(expected), expected)
                self.assertEqual(nav.resolve(ISSUER, [], env=env), ('', {}))

    def test_untrusted_or_uncertain(self):
        for url in ['claude://code/continue?session=last', 'claude://code/new?prompt=bad',
                    'claude://code/continue?session=local_1&prompt=bad', 'claude://claude.ai/new?q=test',
                    'antigravity://open?prompt=send', 'file:///etc', 'https://x@example.org']:
            with self.assertRaises(ValueError):
                nav.resolve({}, [], explicit=url)
        for env in [{}, {'CLAUDE_CODE_SESSION_ID': THREAD},
                    {'CODEX_THREAD_ID': THREAD, 'CLAUDE_CODE_SESSION_ID': THREAD}]:
            self.assertEqual(nav.resolve({}, [], env=env), ('', {}))
        self.assertEqual(nav.resolve({}, [row('agy')], env={'CODEX_THREAD_ID': THREAD}), ('', {}))

    def test_ide_native_target_is_not_a_prompt(self):
        env = {'ANTIGRAVITY_CONVERSATION_ID': THREAD, 'ANTIGRAVITY_ROOT_CONVERSATION_ID': THREAD,
               'CODEX_THREAD_ID': 'inherited'}
        app = row('Antigravity.app/Contents/Resources/bin/language_server')
        target = dict(kind='app', client='antigravity', session=THREAD)
        self.assertEqual(nav.resolve({}, [app], env=env), ('', target))
        self.assertEqual(nav.resolve({}, [app], 'https://example.org/chat/34', env),
                         ('https://example.org/chat/34', {}))
        self.assertEqual(nav.resolve({}, [], env={'ANTIGRAVITY_CONVERSATION_ID': THREAD}), ('', target))

    def test_three_agents_in_both_terminals_and_supera(self):
        for agent in ['codex', 'claude', 'agy']:
            for app in ['Terminal', 'iTerm2']:
                with self.subTest(agent=agent, app=app):
                    live = row(agent, 'ttys008')
                    chain = [row('zsh'), live, row(app)]
                    env = {'CODEX_THREAD_ID': THREAD}
                    self.assertEqual(nav.resolve(ISSUER, chain, env=env), ('', {}))
                    link, target = nav.resolve({}, chain, env=env)
                    self.assertFalse(link)
                    self.assertEqual(target['terminal'], app)
                    self.assertNotIn('exe', target)
                    with patch.object(nav, 'process', return_value=(7, live)), patch.object(
                            nav.subprocess, 'check_output', return_value='true\n') as call:
                        self.assertTrue(nav.focus_terminal(target))
                        command = call.call_args.args[0]
                        self.assertEqual(command[-1], '/dev/ttys008')
                        self.assertNotIn('write text', command[2])
                        for mismatch in [{'started': 'other'}, {'tty': 'ttys001'}, {'client': 'other'},
                                         {'tty': 'x; bad'}, {'terminal': 'other'}]:
                            self.assertFalse(nav.focus_terminal({**target, **mismatch}))
                        call.assert_called_once()

    def test_terminal_identity_not_sent_to_reply_bridge(self):
        main = runpy.run_path(str(CLI))['main']
        ipc = Mock(return_value={'ok': True})
        with patch.dict(os.environ, {'TERM_PROGRAM': 'Apple_Terminal'}, clear=True), patch.object(
                nav, 'process', return_value=(1, row('agy', 'ttys009'))), patch(
                'lib.card_source.from_terminal', return_value=None), patch.dict(
                main.__globals__, dispatch_ipc=ipc, _print_result=lambda _: 0):
            for args in [['card', 'test'], ['render', '<div>test</div>']]:
                self.assertEqual(main(args), 0)
                data = ipc.call_args.args[0]
                self.assertEqual(data['nativeOrigin']['client'], 'antigravity')
                self.assertEqual(set(data['superaSource']), {'parents', 'issuedAt'})
                self.assertNotIn('_chain', str(data))
