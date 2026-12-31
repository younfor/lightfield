"""No live inventory, model, microphone or account required."""
import json
from pathlib import Path
from http.server import BaseHTTPRequestHandler, HTTPServer
import os
import subprocess
import threading
import unittest

from lib.card_turn import turn, answer_for, original, visual_reply, VISUAL_HINT


ROOT = Path(__file__).resolve().parents[1]
SOURCE = dict(id='t7', createdAt=57, harness='codex', revision='a')
OTHER = dict(id='t71', createdAt=80, harness='codex', title='t7')


class Fixture:
    def __init__(self, sessions=None):
        self.sessions = [OTHER, SOURCE] if sessions is None else sessions
        self.plans, self.sends = [], []
        self.delivery = 'sent'
        self.wrong = False
        self.target = SOURCE

    def http(self, base, method, path, payload=None, **kwargs):
        if path == '/api/skydive/source':
            return 200, dict(source=SOURCE)
        if path == '/api/sessions':
            return 200, dict(sessions=self.sessions, harnesses=[dict(id='codex', available=True)])
        if path.endswith('/chat'):
            return 200, self.chat()
        if path == '/api/route/plan':
            self.plans.append(payload)
            if payload.get('createOnly'):
                self.target = dict(id='t8', createdAt=70, harness='codex')
                self.sessions.append(self.target)
                return 200, dict(action='create', routeId='r')
            return 200, dict(action='continue', routeId='r',
                             sessionId='t71' if self.wrong else payload['currentSessionId'])
        if path == '/api/route/dispatch':
            self.sends.append(payload)
            if self.delivery == 'startup' and not payload.get('startupThreadId'):
                return 200, dict(session=self.target, delivery='draft', waitingFor='codex-startup')
            return 200, dict(session=self.target, delivery='sent' if self.delivery == 'startup' else self.delivery)
        raise AssertionError(path)

    def chat(self):
        if self.delivery == 'startup' and len(self.sends) == 1:
            return dict(threadId='native-synthetic', status='ready', messages=[])
        msgs = [dict(role='user', id='u1', text='展开'), dict(role='assistant', id='a1', text='上一次')]
        if self.sends:
            msgs.extend([dict(role='user', id='turn' + str(len(self.sends)), text=self.plans[-1]['text']),
                         dict(role='assistant', text='新回复')])
        return dict(status='ready', messages=msgs)

    def run(self, **data):
        events = []
        cli = {'_http_json': self.http, '_fetch_inventory': lambda base: self.http(base,'GET','/api/sessions')}
        turn(cli, dict(question='展开', card='卡片', **data),
             lambda **item: events.append(item), wait=lambda _: None)
        return events


class CardTurns(unittest.TestCase):
    def test_visual_per_turn_no_relay(self):
        service = Fixture()
        base = service.chat
        def illustrated():
            view = base()
            if service.sends:
                view['messages'][-1]['text'] = '结论\n\x60\x60\x60lightfield\n<div>图<svg viewBox="0 0 80 60"><path d="M1 1L5 5"/></svg></div>\n\x60\x60\x60'
            return view
        service.chat = illustrated
        for _ in range(2):
            reply = service.run(source=SOURCE, visual=True, quote='图中')[-1]
            self.assertEqual(reply['answer'], '结论')
            self.assertEqual(reply['visual'][2][1][0], 'svg')
            self.assertEqual(service.plans[-1]['text'], '展开\n\n引用：图中' + VISUAL_HINT)
            self.assertEqual(service.plans[-1]['currentSessionId'], 't7')
        normal = service.run(source=SOURCE, visual=False)[-1]
        self.assertNotIn('visual', normal)
        self.assertEqual(service.plans[-1]['text'], '展开')
        self.assertEqual(len(service.sends), 3)

    def test_visual_question_is_visible_text_only(self):
        result = visual_reply('说明\n\x60\x60\x60lightfield\n<div><span data-lf-ask="ignore">追问</span></div>\n\x60\x60\x60')
        self.assertEqual(result['visual'][2][0], ['span', {'data-lf-ask':''}, ['追问']])

    def test_bad_visual_preserves_answer(self):
        for code in ['<div>未闭合','<script>x</script>', '<div onclick="bad()"/>',
                     '<div style="background:url(x)"/>','<svg><foreignObject/></svg>',
                     '<!DOCTYPE div><div/>','<div>'*30+'</div>'*30,'<div>'+'x'*25000+'</div>']:
            self.assertEqual(visual_reply('原文\n\x60\x60\x60lightfield\n'+code+'\n\x60\x60\x60'),{'answer':'原文'})
        self.assertEqual(visual_reply('普通回答'),{'answer':'普通回答'})

    def test_exact_target_not_latest_and_no_old_echo(self):
        service = Fixture()
        self.assertEqual(service.run(source=SOURCE)[-1], {'answer': '新回复'})
        self.assertEqual(service.plans[0]['currentSessionId'], 't7')
        self.assertEqual(service.plans[0]['text'], '展开')
        self.assertNotIn('createOnly', service.plans[0])

    def test_title_is_only_presentation_metadata(self):
        service = Fixture([OTHER, dict(SOURCE, title='renamed')])
        bound = service.run(source=dict(SOURCE, title='t71'))[0]['source']
        self.assertEqual((bound['id'], bound['title']), ('t7', 'renamed'))
        self.assertEqual(service.plans[0]['currentSessionId'], 't7')

    def test_recycled_or_missing_id_creates_once_then_reuses(self):
        service = Fixture([OTHER, dict(SOURCE, createdAt=99)])
        bound = service.run(source=SOURCE)[0]['source']
        self.assertEqual(bound['id'], 't8')
        self.assertIn('卡片', service.plans[0]['text'])
        service.run(source=bound, quote='第一项')
        self.assertEqual(service.plans[1]['currentSessionId'], 't8')
        self.assertIn('第一项', service.plans[1]['text'])
        self.assertIsNone(original([dict(SOURCE, archived=True)], SOURCE))

    def test_wrong_route_or_ambiguous_receipt_does_not_resend(self):
        service = Fixture()
        service.wrong = True
        with self.assertRaises(ValueError):
            service.run(source=SOURCE)
        self.assertFalse(service.sends)
        service.wrong = False
        service.delivery = 'draft'
        with self.assertRaises(ValueError):
            service.run(source=SOURCE)
        self.assertEqual(len(service.sends), 1)

    def test_cold_start_only_resumes_same_confirmed_unsent_route(self):
        service = Fixture([])
        service.delivery = 'startup'
        service.run()
        self.assertEqual(service.sends, [dict(routeId='r'), dict(routeId='r', startupThreadId='native-synthetic')])

    def test_busy_then_final_and_no_smart_route(self):
        service = Fixture()
        views = iter([dict(status='ready', messages=[]),
                      dict(status='busy', messages=[dict(role='user', text='展开', id='1'),
                                                    dict(role='assistant', text='处理中')]),
                      dict(status='ready', messages=[dict(role='user', text='展开', id='1'),
                                                     dict(role='assistant', text='完成')])])
        service.chat = lambda: next(views)
        events = service.run(source=SOURCE)
        self.assertEqual(events[-1], {'answer': '完成'})
        self.assertTrue(service.plans[0]['currentOnly'] and service.plans[0]['localOnly'])
        self.assertEqual(len(service.sends), 1)

    def test_conflict_cannot_start_another_route(self):
        service = Fixture()
        http = service.http
        def conflict(base, method, path, *args, **kwargs):
            if path == '/api/route/dispatch':
                return 409, {}
            return http(base, method, path, *args, **kwargs)
        service.http = conflict
        with self.assertRaises(ValueError):
            service.run(source=SOURCE)
        self.assertEqual(len(service.plans), 1)
        self.assertTrue(service.plans[0]['currentOnly'])

    def test_parent_source_reuses_terminal(self):
        service = Fixture()
        service.run(source={'parents':[12, 34], 'issuedAt': 100})
        self.assertEqual(service.plans[0]['currentSessionId'], SOURCE['id'])

    def test_unrelated_turn_never_shown(self):
        self.assertFalse(answer_for([dict(role='user', text='展开', id='1'),
                                     dict(role='user', text='另一个问题', id='2'),
                                     dict(role='assistant', text='不相关')], '展开', set()))

    def test_personal_cli_against_fake_loopback(self):
        cli = Path(os.environ.get('LIGHTFIELD_SUPERA_CLI') or
                   Path.home()/'personal/skydive/pipeline_lab/skills/supera/scripts/supera-cli')
        if not cli.is_file():
            self.skipTest('personal SuperA CLI not installed')
        fixture = Fixture()
        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                body = self.rfile.read(int(self.headers.get('content-length', 0)))
                code, result = fixture.http(None, self.command, self.path, json.loads(body) if body else None)
                self.send_response(code)
                self.end_headers()
                self.wfile.write(json.dumps(result).encode())
            do_POST = do_GET
            def log_message(self, *args):
                pass
        with HTTPServer(('127.0.0.1', 0), Handler) as server:
            threading.Thread(target=server.serve_forever, daemon=True).start()
            try:
                data = {'source':dict(SOURCE, port=server.server_port), 'question':'展开'}
                result = subprocess.run(['/usr/bin/python3','-IBu',str(ROOT/'lib/card_turn.py')],
                                        input=json.dumps(data), text=True, capture_output=True, timeout=8)
                self.assertEqual(json.loads(result.stdout.splitlines()[-1]), {'answer':'新回复'})
            finally:
                server.shutdown()

    def test_new_card_session_defaults_to_claude_with_deepseek_model(self):
        cli_path = Path(os.environ.get('LIGHTFIELD_SUPERA_CLI') or
                        Path.home() / 'personal/skydive/pipeline_lab/skills/supera/scripts/supera-cli')
        if not cli_path.is_file():
            self.skipTest('personal SuperA CLI not installed')
        import runpy
        cli_mod = runpy.run_path(str(cli_path))
        plans = []
        created = dict(id='t9', createdAt=90, harness='claude')

        def fake_http(base, method, path, payload=None, **kwargs):
            if path == '/api/sessions':
                return 200, {
                    'defaultCwd': '/tmp/work',
                    'sessions': [],
                    'harnesses': [
                        {'id': 'codex', 'available': True},
                        {'id': 'antigravity', 'available': True},
                        {'id': 'claude', 'available': True},
                    ],
                }
            if path.startswith('/api/claude/models'):
                return 200, {
                    'defaultModel': 'flux-gemini',
                    'models': [
                        {'id': 'flux-gemini', 'label': 'gemini-4-neon'},
                        {'id': 'flux-deepseek-v41', 'label': 'deepseek-v4-1-flash-1214'},
                    ],
                }
            if path == '/api/route/plan':
                plans.append(payload)
                return 200, {'action': 'create', 'routeId': 'r-cc'}
            if path == '/api/route/dispatch':
                return 200, {'session': created, 'delivery': 'sent'}
            if path.endswith('/chat'):
                return 200, {
                    'status': 'ready',
                    'messages': [
                        {'role': 'user', 'id': 'u-cc', 'text': plans[-1]['text']},
                        {'role': 'assistant', 'text': '来自 CC + deepseek 的回复'},
                    ],
                }
            raise AssertionError(path)

        events = []
        stub_cli = {
            **cli_mod,
            '_http_json': fake_http,
            '_fetch_inventory': lambda base: fake_http(base, 'GET', '/api/sessions'),
        }
        clean_env = {
            k: v for k, v in os.environ.items()
            if k not in ('SUPERA_DEFAULT_HARNESS', 'SUPERA_CLAUDE_MODEL', 'SUPERA_DEFAULT_MODEL', 'SUPERA_MODEL')
        }
        from unittest.mock import patch
        with patch.dict(os.environ, clean_env, clear=True):
            turn(stub_cli, {'question': '展开说说', 'card': '参考卡片'},
                 lambda **item: events.append(item), wait=lambda _: None)
        self.assertEqual(plans[0]['defaultHarness'], 'claude')
        self.assertEqual(plans[0]['initialModel'], 'flux-deepseek-v41')
        self.assertNotIn('\n', plans[0]['text'])
        self.assertEqual(events[-1], {'answer': '来自 CC + deepseek 的回复'})

    def test_claude_single_line_visual_and_quote_and_draft_message(self):
        claude_source = dict(id='t49', createdAt=49, harness='claude', revision='')
        service = Fixture([claude_source])
        service.target = claude_source
        events = service.run(source=claude_source, visual=True, quote='第一行\n第二行')
        sent_text = service.plans[-1]['text']
        self.assertNotRegex(sent_text, r'[\u0000-\u001f\u007f-\u009f\u2028\u2029]')
        self.assertIn('展开', sent_text)
        self.assertIn('引用：第一行 第二行', sent_text)
        self.assertIn('[Lightfield 本轮展示偏好]', sent_text)
        self.assertEqual(events[-1], {'answer': '新回复'})

        # Surface SuperA's explicit draft reason instead of a generic error.
        orig_http = service.http
        def draft_with_reason(base, method, path, payload=None, **kwargs):
            if path == '/api/route/dispatch':
                return 200, dict(session=claude_source, delivery='draft',
                                 message='请在终端中发送多行消息或命令。')
            return orig_http(base, method, path, payload, **kwargs)
        service.http = draft_with_reason
        with self.assertRaisesRegex(ValueError, '请在终端中发送多行消息或命令。'):
            service.run(source=claude_source)
