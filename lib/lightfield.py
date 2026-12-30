"""Lightfield static HTML + inline SVG allowlist sanitizer & streaming dimension detector.

No JavaScript, no event handlers, no external resources, no links/forms/iframes.
"""
from __future__ import annotations

from html import escape
from html.parser import HTMLParser
import os
import re
import time

PROMPT = """
只在最终直接回答问题时，在原 JSON 顶层增加 "canvas":{"width":720,"height":320,"html":"..."}，先写 answer 和原决策，再按宽、高、html 的顺序写 canvas。
每次根据问题重新设计静态 HTML 片段，宽 240–1080 高 100–650 自选。用内联 style、中文排版及按题绘制的内联 SVG，控制在 450 tokens 内。透明桌面上要有可读的衬底，排版留白，文字不要溢出。
先用一句话给出结论，保留风险、费用和待决定项。图形按内容现做，例如语音链路、进度时间线或同尺度对比。简短确认用小画布。仅将次要参数、日志或验证步骤放进 <details><summary>…</summary>…</details>。把 {{answer}} 放在折叠区外，正文用 HTML，SVG 只画图。不要画重复的顶栏、计时器或输入框。
必须在可见正文中单独放一次 {{answer}}，系统会替换为 answer 原文。HTML 属性用单引号。不要脚本、链接、图片、表单、外部资源、假冒系统界面或重复敏感信息。定位、操作、审批、失败、用户只要文字时省略 canvas。
"""


def enabled() -> bool:
    return os.getenv('SKYDIVE_LIGHTFIELD', '1') == '1'


class Outline:
    """Emit dimensions once. No unfinished JSON, text or markup reaches the UI."""

    _size = re.compile(
        r'"canvas"\s*:\s*\{\s*"width"\s*:\s*([0-9]{3,4})\s*,'
        r'\s*"height"\s*:\s*([0-9]{3})\s*,\s*"html"\s*:\s*"'
    )

    def __init__(self, emit):
        self.emit = emit
        self.prefix = ''

    def __call__(self, chunk: str):
        if self.emit is None:
            return
        self.prefix += chunk[: 4096 - len(self.prefix)]
        match = self._size.search(self.prefix)
        if match:
            width, height = map(int, match.groups())
            if 240 <= width <= 1080 and 100 <= height <= 650:
                self.emit({'width': width, 'height': height})
        if match or len(self.prefix) >= 4096:
            self.emit = None
            self.prefix = ''


class _Fragment(HTMLParser):
    tags = frozenset(
        (
            'div span main section article aside header footer figure figcaption p br hr '
            'strong b small em i h1 h2 h3 h4 ol ul li dl dt dd table thead tbody tr th td '
            'pre code blockquote sup sub details summary svg g path line polyline polygon rect circle ellipse '
            'text tspan defs lineargradient radialgradient stop title desc'
        ).split()
    )

    def __init__(self):
        super().__init__()
        self.slots = 0
        self.text_parts: list[str] = []

    def handle_starttag(self, tag: str, attrs):
        if tag not in self.tags:
            raise ValueError(f'disallowed_tag:{tag}')
        for name, value in attrs:
            if (
                name.startswith('on')
                or ':' in name
                or name in ('src', 'href', 'srcdoc', 'autofocus')
                or re.search(r'url\s*\(|@import|javascript:|data:', value or '', re.I)
            ):
                raise ValueError(f'disallowed_attr:{name}')

    def handle_data(self, data: str):
        self.slots += data.count('{{answer}}')
        stripped = data.strip()
        if stripped:
            self.text_parts.append(stripped)


def render_fields(canvas: dict, answer: str, elapsed_ms: float = 0.0) -> dict:
    """Validate a SkyDive-style canvas dict containing one `{{answer}}` slot."""
    if not enabled() or not isinstance(canvas, dict) or not isinstance(answer, str) or not answer.strip():
        return {}
    w, h, markup = (canvas.get(k) for k in ('width', 'height', 'html'))
    if not (
        type(w) is int
        and 240 <= w <= 1080
        and type(h) is int
        and 100 <= h <= 650
        and isinstance(markup, str)
        and len(markup) <= 12000
        and markup.count('{{answer}}') == 1
    ):
        return {}
    start = time.monotonic()
    try:
        doc = _Fragment()
        doc.feed(markup)
        doc.close()
        if doc.slots != 1:
            return {}
        html = markup.replace('{{answer}}', escape(answer).replace('\n', '<br>'))
        if len(html.encode('utf-8')) > 24000:
            return {}
    except (ValueError, AssertionError, OverflowError):
        return {}
    return {
        'lightfield': dict(
            width=w,
            height=h,
            html=html,
            plain=answer,
            requestMs=round(elapsed_ms),
            validationMs=round((time.monotonic() - start) * 1000, 2),
        )
    }


def sanitize_standalone(
    markup: str,
    *,
    width: int = 720,
    height: int = 340,
    plain: str = '',
    request_ms: int = 0,
) -> dict:
    """Validate standalone HTML+SVG markup (with or without `{{answer}}` slot).

    Enforces the exact same strict tag/attribute/size sandbox as `render_fields`.
    """
    if not (
        type(width) is int
        and 240 <= width <= 1080
        and type(height) is int
        and 100 <= height <= 650
        and isinstance(markup, str)
        and markup.strip()
        and len(markup) <= 24000
    ):
        return {}
    if '{{answer}}' in markup:
        answer = plain.strip()
        if not answer:
            return {}
        return render_fields({'width': width, 'height': height, 'html': markup}, answer, request_ms)

    start = time.monotonic()
    try:
        doc = _Fragment()
        doc.feed(markup)
        doc.close()
        if len(markup.encode('utf-8')) > 24000:
            return {}
        fallback_plain = plain.strip() or ' '.join(doc.text_parts).strip()
        if not fallback_plain:
            return {}
    except (ValueError, AssertionError, OverflowError):
        return {}
    return {
        'lightfield': dict(
            width=width,
            height=height,
            html=markup,
            plain=fallback_plain,
            requestMs=max(0, int(request_ms)),
            validationMs=round((time.monotonic() - start) * 1000, 2),
        )
    }
