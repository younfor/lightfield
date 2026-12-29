"""Built-in offline koi showcase for `lightfield-cli render --preview`."""
from __future__ import annotations

from lib.lightfield import render_fields

PREVIEW_SIZE = {'width': 850, 'height': 354}
PREVIEW_ANSWER = 'Lightfield 让回答\n直接在桌面成形。'

DESIGN = """<div style='position:relative;height:350px;color:#f9f4de;border-radius:33px 138px 33px 90px;background:radial-gradient(ellipse at 90% 0%,#147779,#0d3f4e 48%,#0c2636 88%);padding:45px 55px;overflow:hidden'>
<svg style='position:absolute;right:0;top:0' width='425' height='350' viewBox='0 0 425 350'>
<g fill='none' stroke='#89ead3' stroke-width='1'>
<ellipse cx='243' cy='168' rx='226' ry='159' opacity='.18' transform='rotate(-34 243 168)'/>
<ellipse cx='243' cy='168' rx='201' ry='137' opacity='.27' transform='rotate(-34 243 168)'/>
<ellipse cx='243' cy='168' rx='184' ry='120' opacity='.49' transform='rotate(-34 243 168)'/>
<path d='M9 316Q98 287 120 192T331 2' opacity='.32'/></g>
<circle cx='236' cy='167' r='96' fill='#ef7e46'/>
<circle cx='236' cy='167' r='80' fill='#ffc479'/>
<path d='M119 134Q79 83 115 40Q98 91 153 106Q142 58 168 35Q144 112 181 123Z' fill='#edf9db'/>
<path d='M113 65Q115 157 203 117Q333 38 379 205Q327 153 244 216Q130 282 113 65Z' fill='#fff3d4'/>
<path d='M139 152Q171 180 185 129Q248 101 248 154Q210 178 212 221Q174 226 139 152Z' fill='#ee5a35'/>
<path d='M271 102Q345 105 366 174Q351 194 310 179Q248 151 271 102Z' fill='#f46438'/>
<path d='M260 164Q214 169 222 255Q280 230 260 164' fill='#ffdeaa'/>
<path d='M256 169Q247 212 229 245M258 170Q262 198 238 231' stroke='#dc7945' fill='none'/>
<circle cx='336' cy='157' r='6' fill='#112f42'/><circle cx='337' cy='155' r='2' fill='white'/>
<g stroke='#acfff6' fill='none'><circle cx='386' cy='160' r='5'/><circle cx='391' cy='139' r='9'/><circle cx='372' cy='114' r='3'/></g>
</svg>
<div style='color:#9fe2d2;letter-spacing:3px;font-size:14px'>LIGHTFIELD　 /　 01</div>
<div style='font:600 43px/1.29 Songti SC;margin-top:26px'>{{answer}}</div>
<div style='margin-top:22px;color:#abdfdc;font-size:16px;letter-spacing:1px'>每次提问，重新设计文字与图形。</div>
<small style='display:block;margin-top:14px;color:#aac2c6;font-size:13px'>离线示例　·　慢速试映，日常回答无需等待</small></div>"""


def build_preview_payload() -> dict:
    return render_fields(dict(PREVIEW_SIZE, html=DESIGN), PREVIEW_ANSWER, 0)
