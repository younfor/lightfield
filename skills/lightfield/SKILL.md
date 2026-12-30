---
name: lightfield
description: 在 macOS 桌面上脱离对话框直接渲染回答：支持 Lightfield 渐进式 HTML + 内联 SVG 画布（轮廓 → 正文 → 排版与矢量图形，零 JS 安全沙盒）、原生 Markdown 桌面备注卡、置顶 Markdown 便签浮窗、轻量气泡通知与屏幕标注。完全独立可用（展示无需麦克风、录屏权限或 API Key），支持交互画布的 SkyDive 在线时可复用其浮层。用户说“用 Lightfield 渲染”、“在桌面画一个图/卡片展示”、“贴一张桌面备注卡”、“挂到桌面便签”或 Agent 想在桌面直观呈现定制排版/图表/摘要时使用。
no_vision: true
priority: 92
triggers:
  - lightfield
  - 桌面渲染
  - 桌面画布
  - 桌面备注卡
  - 贴张卡片
  - 挂到桌面便签
  - lightfield-cli
---

# Lightfield Desktop Rendering Skill（独立可用 · HTML+SVG + Markdown 原生桌面层）

让任意 Agent（Claude Code / Codex / Antigravity / SuperA / SkyDive / Shell 脚本）通过 `lightfield-cli` 直接在 macOS 桌面上呈现定制界面：
- **Lightfield 定制画布（`render`）**：每次按问题现写的静态 HTML + 内联 SVG，经过严格白名单与非持久 WebKit 沙盒（禁 JS、禁外链、禁事件、禁表单、横向溢出回退纯文本，纵向按内容增高，超出屏幕时正文可滚动），支持**鼠标选字 + `⌘C` 复制**、顶栏的**追问、复制、最小化和关闭**按钮、`Esc` 关闭、拖动顶栏移动，不抢前台焦点、自带渲染耗时条。
- **原生 Markdown 备注卡（`card`）**、**置顶 Markdown 便签（`note`）**、**轻量气泡（`toast`）**、**屏幕标注（`draw`）**。
- **独立与接入双模式**：无需启动 SkyDive 即可独立拉起轻量原生 `lightfield-host`（空闲 5 分钟自动退出）；支持交互画布的 SkyDive 在线时，优先通过 `~/.local/state/skydive/control.sock` 复用 SkyDive。旧版 SkyDive 在线时，定制画布自动使用独立宿主，划词追问仍转给 SkyDive。

## 不启动 SkyDive 也能追问

独立画布的麦克风和 Markdown 卡片的「语音对话」都会打开本机对话面板。只在主动开启语音时申请麦克风和语音识别权限。中文听写在本机完成，停顿后发送文字，可持续多轮。也可以直接打字。点「暂停听写」停止收音，点「结束对话」或按 Esc 同时丢弃尚未发送的队列。已投递的消息仍保留在 SuperA 中。

请保持本机 SuperA 可用。独立宿主通过个人版 `supera-cli` 的本机接口投递，默认从 `~/personal/skydive/pipeline_lab/skills/supera/scripts/supera-cli` 加载。其他安装位置可在启动宿主前设置 `LIGHTFIELD_SUPERA_CLI` 指向受信任的 Python 版脚本。非默认端口可设置 `SUPERA_PORT`。

从 SuperA 发卡会带上会话身份。命令行发卡会在首次追问时尝试匹配发卡终端，也可在子命令前明确传入 `--supera-session t1 --supera-created-at <毫秒时间戳>`。原会话不可用或未匹配时，为该卡新建一个会话，首次附上最多 2000 字卡片正文作为参考。后续沿用同一会话。投递结果不明时暂停，避免自动重发。

## 常用命令

图文画布和 Markdown 卡片默认常驻，可点 × 关闭。发卡时省略 `--duration`，仅在用户需要定时关闭时指定秒数（如 `--duration 120`）。内置 `--preview` 试映仍默认显示 10 秒。

### 1. Lightfield 桌面 HTML + SVG 画布（`render`）
```bash
# 查看内置慢速试映（0.1s 轮廓 → 1.1s 正文 → 2.3s 水纹与锦鲤 → 10s 自动收起）
lightfield-cli render --preview --slow

# 现场设计静态 HTML + 内联 SVG 直接渲染到桌面
cat <<'HTML' | lightfield-cli render --width 760 --height 320 --plain "PNS 控制面与数据面分离" --stdin
<div style='height:320px;padding:34px 40px;border-radius:26px;color:#f4f7fb;background:linear-gradient(135deg,#0f293a,#154c5e);overflow:hidden'>
  <div style='font-size:13px;letter-spacing:2px;color:#8ee5d4'>ARCHITECTURE</div>
  <div style='font:600 30px/1.35 PingFang SC;margin-top:12px'>{{answer}}</div>
  <svg width='680' height='120' viewBox='0 0 680 120' style='margin-top:18px'>
    <rect x='0' y='20' width='260' height='74' rx='16' fill='#1c6578' stroke='#8ee5d4'/>
    <text x='130' y='63' text-anchor='middle' fill='#fff' font-size='18'>控制面 · 鉴权与审计</text>
    <path d='M278 57 H394' stroke='#8ee5d4' stroke-width='2.5'/>
    <rect x='410' y='20' width='260' height='74' rx='16' fill='#184e63' stroke='#8ee5d4'/>
    <text x='540' y='63' text-anchor='middle' fill='#fff' font-size='18'>数据面 · 封闭域执行</text>
  </svg>
</div>
HTML
```
交互建议：用 HTML 排正文，SVG 仅绘图。正文和 SVG 的 text、tspan 可直接拖选。用 `<details><summary>点击展开</summary>补充内容</details>` 添加可展开区域，外层不要设置裁切内容的固定高度。短命令用 `<code data-lf-select>命令</code>` 单击全选，再按 ⌘C 复制。不要用静态方块模拟按钮。顶栏负责移动窗口。无需添加网页脚本。

约束：宽 `240–1080`、高 `100–650`、UTF-8 `<= 24 KB`、仅静态 HTML + 内联 `style` + 内联 `<svg>`（禁止 `<script>`、`on*`、`src`/`href`、`url()`/`data:`）。

### 2. 原生 Markdown 备注卡 / 置顶便签 / 气泡 / 清屏
```bash
lightfield-cli card --title "排查结论" "### 根因\n- **状态**：\`200 OK\`\n- **下一步**：直接合入"
lightfield-cli note --preview "# 待办\n- [x] 完成验证\n- [ ] 推进评审"
lightfield-cli toast "构建完成：**0** 个错误"
lightfield-cli clear --all
lightfield-cli status
```

加 `--standalone` 可强制走独立宿主，忽略正在运行的 SkyDive。
