"""Unit & real native Swift E2E tests for standalone Lightfield CLI and sanitizer."""
from __future__ import annotations

import json
import os
import pathlib
import stat
import subprocess
import sys
import tempfile
import time
import unittest

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT))

from lib import lightfield, preview

CLI_PATH = REPO_ROOT / 'skills' / 'lightfield' / 'scripts' / 'lightfield-cli'
SKILL_MD = REPO_ROOT / 'skills' / 'lightfield' / 'SKILL.md'


def _run_cli(*args: str, stdin_text: str | None = None, timeout: float = 30.0) -> tuple[int, dict]:
    res = subprocess.run(
        [str(CLI_PATH), *args],
        input=stdin_text,
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    lines = (res.stdout or '').strip().splitlines()
    payload = json.loads(lines[-1]) if lines else {'ok': False, 'stderr': res.stderr}
    return res.returncode, payload


class TestLightfieldSanitizer(unittest.TestCase):
    def test_question_is_inert_markup(self):
        self.assertTrue(lightfield.sanitize_standalone('<span data-lf-ask>哪一步最慢？</span>'))
        self.assertFalse(lightfield.sanitize_standalone('<span data-lf-ask onclick="send()">发送</span>'))

    def test_native_disclosure_and_selectable_code(self):
        snippet = '<details><summary>展开</summary><code data-lf-select>hello</code></details>'
        self.assertTrue(lightfield.sanitize_standalone(snippet))
        for attr in ('ontoggle="alert(1)"', 'onclick="x"', 'href="https://invalid.test"'):
            self.assertFalse(lightfield.sanitize_standalone(snippet.replace('<details', '<details ' + attr)))

    def test_valid_render_fields_and_preview(self):
        out = preview.build_preview_payload()
        self.assertIn('lightfield', out)
        lf = out['lightfield']
        self.assertEqual(lf['width'], 850)
        self.assertEqual(lf['height'], 354)
        self.assertIn('Lightfield 让回答<br>直接在桌面成形。', lf['html'])

    def test_standalone_sanitizer_accepts_static_html_svg(self):
        html = (
            "<div style='height:200px;background:#0c2636;color:#fff;padding:24px'>"
            "<h2>Hello</h2><svg width='100' height='40'><circle cx='20' cy='20' r='10' fill='#8ee5d4'/></svg></div>"
        )
        res = lightfield.sanitize_standalone(html, width=480, height=200)
        self.assertIn('lightfield', res)
        self.assertEqual(res['lightfield']['plain'], 'Hello')

    def test_sanitizer_blocks_scripts_events_and_external_refs(self):
        bad_cases = [
            "<div onclick='alert(1)'>hi</div>",
            "<script>alert(1)</script><div>hi</div>",
            "<a href='https://example.com'>hi</a>",
            "<img src='https://example.com/a.png'><div>hi</div>",
            "<div style='background:url(https://evil.test/x)'>hi</div>",
            "<div style='background:data:image/png;base64,AAA'>hi</div>",
        ]
        for bad in bad_cases:
            self.assertEqual(lightfield.sanitize_standalone(bad, width=480, height=200), {}, bad)

    def test_sanitizer_enforces_bounds(self):
        html = "<div>Hello</div>"
        self.assertEqual(lightfield.sanitize_standalone(html, width=100, height=200), {})
        self.assertEqual(lightfield.sanitize_standalone(html, width=1400, height=200), {})
        self.assertEqual(lightfield.sanitize_standalone(html, width=480, height=50), {})
        self.assertEqual(lightfield.sanitize_standalone(html, width=480, height=900), {})


class TestCanvasRouting(unittest.TestCase):
    def test_example_fits_content_unless_height_supplied(self):
        import runpy
        from unittest.mock import Mock, patch

        main = runpy.run_path(str(CLI_PATH))['main']
        sample = CLI_PATH.parents[1] / 'examples' / 'local-voice.html'
        for options, height in [([], 100), (['--height', '240'], 240)]:
            ipc = Mock(return_value={'ok': True})
            with patch.dict(main.__globals__, dispatch_ipc=ipc, _card_origin=dict, _print_result=lambda _: 0):
                self.assertEqual(main(['render', '--file', str(sample), *options]), 0)
                canvas = ipc.call_args.args[0]['lightfield']
                self.assertEqual(canvas['height'], height)
                self.assertIn('<details', canvas['html'])

    def test_origin_is_separate_from_supera_and_preview(self):
        import runpy
        from unittest.mock import Mock, patch
        main = runpy.run_path(str(CLI_PATH))['main']
        ipc = Mock(return_value={'ok': True})
        thread = '12345678-1234-1234-1234-123456789abc'
        with patch.dict(os.environ, {'CODEX_THREAD_ID': thread}, clear=True), patch.dict(
                main.__globals__, dispatch_ipc=ipc, _card_origin=dict, _print_result=lambda res: int(not res['ok'])):
            for args in (['card', 'hello'], ['render', '<div>hello</div>']):
                self.assertEqual(main(args), 0)
                self.assertEqual(ipc.call_args.args[0]['sourceURL'], 'codex://threads/' + thread)
                self.assertEqual(main(['--supera-session', 't1', '--supera-created-at', '42', *args]), 0)
                self.assertFalse(ipc.call_args.args[0]['sourceURL'])
                url = 'https://example.org/chat/2'
                self.assertEqual(main(['--source-url', url, *args]), 0)
                self.assertEqual(ipc.call_args.args[0]['sourceURL'], url)
                self.assertNotIn('sourceURL', ipc.call_args.args[0]['superaSource'])
            self.assertEqual(main(['render', '--preview']), 0)
            self.assertTrue(ipc.call_args.args[0]['preview'])
            self.assertNotIn('sourceURL', ipc.call_args.args[0])
            ipc.reset_mock()
            for url in ('file:///tmp', 'javascript:void(0)', 'https://a:b@example.org', 'codex://threads/new'):
                self.assertEqual(main(['--source-url', url, 'card', 'x']), 1)
            ipc.assert_not_called()

    def test_card_timeouts(self):
        import runpy
        from unittest.mock import Mock, patch

        main = runpy.run_path(str(CLI_PATH))['main']
        for args, seconds in [
            (['render', '<div>Hello</div>'], 0),
            (['lightfield', '-d', '45', '<div>Hello</div>'], 45),
            (['render', '--preview'], 10),
            (['render', '--preview', '-d', '45'], 45),
            (['render', '--preview', '-d', '0'], 0),
            (['card', 'Hello'], 0),
            (['card', '-d', '30', 'Hello'], 30),
            (['toast', 'Hello'], 10),
            (['draw', '--items', '[{"type":"circle","xy":[50,50]}]'], 18),
        ]:
            ipc = Mock(return_value={'ok': True})
            with self.subTest(args=args), patch.dict(main.__globals__, dispatch_ipc=ipc,
                                                   _card_origin=dict, _print_result=lambda _: 0):
                self.assertEqual(main(args), 0)
                self.assertEqual(ipc.call_args.args[0]['duration'], seconds)

    def test_card_stays_with_source_even_when_skydive_is_live(self):
        import runpy
        from unittest.mock import Mock, patch

        cli = runpy.run_path(str(CLI_PATH))
        send = cli['dispatch_ipc']
        for op in ('lightfield_prepare', 'lightfield', 'lightfield_dismiss', 'card'):
            ipc = Mock(return_value={'ok': True, 'directCardReplies': True})
            data = {'op': op, 'superaSource': {'id': 't3', 'createdAt': 88}}
            with patch.dict(send.__globals__, _send_unix=ipc):
                self.assertTrue(send(data)['ok'])
            self.assertTrue(all(c.args[0] == cli['OVERLAY_SOCK'] for c in ipc.call_args_list))
            self.assertEqual(ipc.call_args.args[1], data)

    def test_upgrade_between_cards_only(self):
        import runpy
        from unittest.mock import Mock, patch

        send = runpy.run_path(str(CLI_PATH))['dispatch_ipc']
        old = dict(mode='standalone', directCardReplies=True, livingReplies=True, styledFollowups=True, lightfieldActive=False,
                   lightfieldPreparing=False, overlayVisible=False, notesOpen=False, toastVisible=False,
                   conversationOpen=False, voiceActive=False, cardTalkAvailable=False)
        for flags in ({}, {'lightfieldActive': True}, {'voiceActive': True}, {'notesOpen': True},
                      {'cardOriginNavigation': True}, {'lightfieldActive': None}):
            ipc = Mock(side_effect=[dict(old, **flags), {'ok':True}, {'ok':True}])
            sock = Mock()
            sock.exists.return_value = False
            with patch.dict(send.__globals__, _send_unix=ipc, OVERLAY_SOCK=sock):
                send({'op':'lightfield'}, overlay_sock=sock)
            ops = [c.args[1]['op'] for c in ipc.call_args_list]
            self.assertEqual('quit' in ops, not flags)

    def test_no_silent_downgrade_to_relay_host(self):
        import runpy
        from unittest.mock import Mock, patch

        send = runpy.run_path(str(CLI_PATH))['dispatch_ipc']
        ipc = Mock(return_value={'ok': True, 'mode': 'standalone'})
        with patch.dict(send.__globals__, _send_unix=ipc):
            self.assertFalse(send({'op': 'lightfield'})['ok'])
        self.assertEqual([c.args[1]['op'] for c in ipc.call_args_list], ['status'])

    def test_source_matches_live_ancestor_only(self):
        from lib.card_source import _terminal_source
        origin = dict(state='live', address='t1', created_ms=123, pid=12,
                      foreground=dict(pid=32), labels={'supera.owner': 'native'})
        other = dict(origin, pid=15, foreground=None, address='t2')
        self.assertEqual(_terminal_source([other, origin], [32, 15], 125),
                         {'id': 't1', 'createdAt': 123})
        origin['labels'].update({'supera.title': 'generated', 'supera.manualTitle': 'SkyDive'})
        self.assertEqual(_terminal_source([origin], [32], 125),
                         {'id': 't1', 'createdAt': 123, 'title': 'SkyDive'})
        for rows in ([other], [origin, origin], [dict(origin, created_ms=130)],
                     [dict(origin, state='finished')], [dict(origin, labels={})]):
            self.assertIsNone(_terminal_source(rows, [32], 125))


class TestStandaloneLightfieldE2E(unittest.TestCase):
    def test_packaging_files(self):
        self.assertTrue(SKILL_MD.is_file())
        self.assertTrue(CLI_PATH.is_file())
        self.assertTrue(os.access(CLI_PATH, os.X_OK))

    def test_native_dismiss_countdown(self):
        with tempfile.TemporaryDirectory(dir='/tmp', prefix='lf-time-') as td:
            sock = pathlib.Path(td) / 'overlay.sock'

            def command(*args):
                rc, response = _run_cli('--socket', str(sock), *args)
                self.assertEqual(rc, 0, response)
                return response

            def wait_for(**expected):
                end = time.monotonic() + 5
                while time.monotonic() < end:
                    status = command('status')['standalone']
                    if all(status.get(k) == v for k, v in expected.items()):
                        return
                    time.sleep(0.08)
                self.fail(f'{expected} not observed, last status: {status}')

            try:
                command('render', '--preview', '--duration', '3')
                wait_for(lightfieldCountdown='3 秒后关闭')
                wait_for(lightfieldCountdown='2 秒后关闭')
                wait_for(lightfieldCountdown='1 秒后关闭')
                wait_for(lightfieldActive=False, lightfieldCountdown='')

                command('card', '--duration', '2', 'Countdown')
                wait_for(cardCountdown='2 秒后关闭')
                wait_for(cardCountdown='1 秒后关闭')
                wait_for(overlayVisible=False, cardCountdown='')

                command('render', '--preview', '--duration', '2')
                wait_for(lightfieldCountdown='2 秒后关闭')
                command('render', '--preview', '--duration', '0')
                command('card', '--sticky', 'Pinned')
                wait_for(lightfieldActive=True, lightfieldCountdown='',
                         overlayVisible=True, cardCountdown='')
                command('render', '--preview', '--duration', '2')
                wait_for(lightfieldCountdown='2 秒后关闭')
                command('card', '--duration', '2', 'Temporary')
                wait_for(cardCountdown='2 秒后关闭')
                command('render', '<div>Persistent answer</div>')
                command('card', 'Persistent card')
                time.sleep(2.2)
                wait_for(lightfieldActive=True, lightfieldCountdown='',
                         overlayVisible=True, cardCountdown='')
                command('clear', '--instant')
                wait_for(lightfieldActive=False, overlayVisible=False)
            finally:
                command('quit')

    def test_full_standalone_host_lifecycle(self):
        with tempfile.TemporaryDirectory(dir='/tmp', prefix='lf-') as td:
            sock = pathlib.Path(td) / 'overlay.sock'

            rc, st0 = _run_cli('--socket', str(sock), 'status')
            self.assertEqual(rc, 0)
            self.assertEqual(st0['active_mode'], 'idle')

            try:
                # Pre-warm outline
                rc, r_prep = _run_cli('--socket', str(sock), 'prepare', '--width', '640', '--height', '260')
                self.assertEqual(rc, 0, r_prep)
                self.assertTrue(r_prep['ok'])
                self.assertEqual(stat.S_IMODE(sock.stat().st_mode), 0o600)

                # Render custom HTML + SVG via stdin
                html = (
                    "<div style='height:260px;padding:28px 34px;border-radius:20px;background:#0d2d3d;color:#fff'>"
                    "<div style='font-size:24px;font-weight:600'>{{answer}}</div>"
                    "<svg width='300' height='60' viewBox='0 0 300 60'>"
                    "<rect x='0' y='15' width='120' height='30' rx='8' fill='#1c6578'/>"
                    "</svg></div>"
                )
                rc, r_lf = _run_cli(
                    '--socket', str(sock),
                    'render', '--width', '640', '--height', '260', '--duration', '3',
                    '--plain', '独立 Lightfield 渲染成功', '--stdin',
                    stdin_text=html,
                )
                self.assertEqual(rc, 0, r_lf)
                self.assertTrue(r_lf['ok'])
                self.assertEqual(r_lf['mode'], 'standalone')
                _, status = _run_cli('--socket', str(sock), 'status')
                self.assertTrue(status['standalone']['canvasTalkAvailable'])
                self.assertFalse(status['standalone']['voiceActive'])

                # Reject unsafe HTML cleanly
                rc, r_bad = _run_cli(
                    '--socket', str(sock),
                    'render', '<script>alert(1)</script><div>bad</div>',
                )
                self.assertNotEqual(rc, 0)
                self.assertFalse(r_bad['ok'])

                # Built-in koi preview
                rc, r_prev = _run_cli('--socket', str(sock), 'render', '--preview', '--duration', '3')
                self.assertEqual(rc, 0, r_prev)
                self.assertTrue(r_prev['ok'])

                # Dismiss Lightfield
                rc, r_dis = _run_cli('--socket', str(sock), 'render', '--dismiss')
                self.assertEqual(rc, 0, r_dis)

                # Markdown card + note + toast + clear
                rc, r_card = _run_cli('--socket', str(sock), 'card', '--title', 'LF', '--duration', '2', '### OK\\n- `1`')
                self.assertEqual(rc, 0, r_card)
                _, status = _run_cli('--socket', str(sock), 'status')
                self.assertTrue(status['standalone']['cardTalkAvailable'])
                self.assertFalse(status['standalone']['voiceActive'])

                rc, r_note = _run_cli('--socket', str(sock), 'note', '--preview', '# Memo')
                self.assertEqual(rc, 0, r_note)
                self.assertTrue(r_note['preview'])

                rc, r_toast = _run_cli('--socket', str(sock), 'toast', '--duration', '2', '完成：**ok**')
                self.assertEqual(rc, 0, r_toast)

                rc, r_clr = _run_cli('--socket', str(sock), 'clear', '--all', '--instant')
                self.assertEqual(rc, 0, r_clr)
            finally:
                rc, r_quit = _run_cli('--socket', str(sock), 'quit')
                self.assertEqual(rc, 0, r_quit)
                deadline = time.monotonic() + 3.0
                while sock.exists() and time.monotonic() < deadline:
                    time.sleep(0.05)
                self.assertFalse(sock.exists())


if __name__ == '__main__':
    unittest.main()
