---
name: lightfield
description: 在 macOS 桌面上脱离对话框直接渲染回答：支持 Lightfield 渐进式 HTML + 内联 SVG 画布（轮廓 → 正文 → 排版与矢量图形，零 JS 安全沙盒）、原生 Markdown 桌面备注卡、置顶 Markdown 便签浮窗、轻量气泡通知与屏幕标注。完全独立可用（展示无需麦克风、录屏权限或 API Key），卡片追问直达 SuperA 原会话。用户说“用 Lightfield 渲染”、“在桌面画一个图/卡片展示”、“贴一张桌面备注卡”、“挂到桌面便签”或 Agent 想在桌面直观呈现定制排版/图表/摘要时使用。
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
- **Lightfield 定制画布（`render`）**：每次按问题现写的静态 HTML + 内联 SVG，经过严格白名单与非持久 WebKit 沙盒（禁 JS、禁外链、禁事件、禁表单、横向溢出回退纯文本，纵向按内容增高，超出屏幕时正文可滚动），支持**鼠标选字 + `⌘C` 复制**、顶栏的**追问、复制、最小化和关闭**按钮、`Esc` 关闭、拖动顶栏移动，不抢前台焦点。渲染完成后点顶栏时钟查看各阶段耗时。
- **原生 Markdown 备注卡（`card`）**、**置顶 Markdown 便签（`note`）**、**轻量气泡（`toast`）**、**屏幕标注（`draw`）**。
- **原会话追问**。画布和卡片由 Lightfield 独立显示。即使 SkyDive 在线，打字、引用和语音追问也直接送到 SuperA。图文回复追加在原卡内，Markdown 卡原位更新。

## 不启动 SkyDive 也能追问

图文卡点顶栏麦克风即可在原卡听写，Markdown 卡点「语音对话」。默认关闭。首次成功开启后，本机会记住开关，新卡在权限有效时自动开始，中文听写停顿后自动发送到 SuperA。收起或关闭卡片只停本次收音。再次点麦克风，或在语音面板暂停听写、结束对话，即可关闭后续自动听写。试映不自动收音。

顶栏箭头按发卡来源跳转。追问和听写仍走 SuperA，跳转不会投递文字，也不会改写追问目标。

- SuperA 内的会话以 ID 和创建时间为准，通过本机网页打开。嵌在 SuperA 内的 CLI 优先回到相应任务。
- Codex App 使用 `CODEX_THREAD_ID`。Claude Code 桌面会话使用可信的 `local_` 标识，云端会话支持 Claude 会话链接。普通 CLI UUID 不会被拼成桌面 ID。
- Codex CLI、Claude Code CLI 和 Antigravity CLI 在 macOS Terminal 或 iTerm2 中优先返回原标签页。首次使用可能需要允许自动化。只选择仍持有原终端的进程，不另开窗口、不执行恢复命令。tmux、screen、远程和后台模式无法保证定位标签页。
- Antigravity App 优先使用发卡方显式提供的 HTTPS 会话链接。只有会话 ID 时，尝试在已授权的辅助功能中匹配原会话控件。没有精确匹配则只激活应用，并提示未定位。Claude 桌面会话缺少链接时也可使用这一方式。

需要显式指定时，在子命令前加 `--source-url`，支持 HTTPS、`codex://threads/<UUID>`、`claude://claude.ai/chat/<UUID>` 和 `claude://code/continue?session=local_<ID>`。也可由发卡程序设置 `LIGHTFIELD_SOURCE_URL`。只用发卡环境确认的原链接，不猜测 ID，不携带凭据，不从回答正文提取链接。

请保持本机 SuperA 可用。独立宿主通过个人版 `supera-cli` 的本机接口投递，默认从 `~/personal/skydive/pipeline_lab/skills/supera/scripts/supera-cli` 加载。其他安装位置可在启动宿主前设置 `LIGHTFIELD_SUPERA_CLI` 指向受信任的 Python 版脚本。非默认端口可设置 `SUPERA_PORT`。

SuperA 发卡时传入会话身份。终端发卡时按进程父链和终端创建时间识别来源，不按标题或最近使用时间猜测。也可在子命令前传入 `--supera-session t1 --supera-created-at <毫秒时间戳>`。原会话不存在时，首次追问为这张卡新建会话，附上最多 2000 字原文，后续沿用。投递结果不明时停止，不自动重发。

## 按回答设计首屏

- 先给一句短结论和对用户的影响。风险、费用边界、失败和待决定项留在首屏。简短确认用小画布。
- 每次根据内容重新设计正文。语音设置可画输入、推理、输出的路径，区分本地语音费和模型费用。任务进度可画时间线，比较数据用同尺度图。只画能说明问题的图形。
- 用原生 `<details><summary>配置与验证</summary>…</details>` 收起参数、日志或测试过程。摘要只引用已验证的事实。正文使用自然高度，避免固定高度和裁切。不要画假按钮、重复顶栏、输入框或计时器。
- 一次生成静态 HTML 和内联 SVG。直接显示结论，交给宿主绘制轮廓、图形入场和渲染明细，无需额外模型请求或延时。

[本地语音示例](examples/local-voice.html) 展示了一种波形图、处理路径与验证折叠区的组合。可用 `lightfield-cli render --width 744 --file examples/local-voice.html` 在本技能目录试映。其他题目需按内容重新设计。

省略 `--height` 时从 100 像素起按内容增高。需要特定最小高度时显式指定。确认来源后，顶栏和输入框显示会话名或编号。发送状态、错误和显式倒计时仍在输入框上方显示。

## 把追问放回原卡

如果确实有值得继续探索的分支，在正文末尾放一至三个简短的 `<span data-lf-ask>哪一步最慢？</span>`。使用单行纯文本，不嵌套标签，不填隐藏指令，最多 80 个字符。宿主绘制箭头，点击只填入草稿，用户确认后才发送。建议围绕当前内容写，例如比较中的「只看延迟会怎么选？」。没有有用的追问就省略。

图文卡输入框右边的「连续图文」默认开启，点击「图文已开」可关闭。开启时，这张卡的文字和语音追问都会附加本轮排版偏好，可能增加输出用量。原会话直接给出简短正文，适合图解时再附一段名为 ```lightfield``` 的 Markdown 围栏。围栏内使用一个 div 根节点、闭合的 XHTML、内联 style 和可选的内联 SVG。图文会追加在原卡中，可展开历史。简单确认只回文字即可。斜杠命令不附加偏好。方案可使用 details 和 summary 收起次要说明，或用纯文字 span 加空的 data-lf-ask 属性预填追问。多项编号建议即使只返回 Markdown，也会在本机排成可展开的分项，点击「追问此项」引用该标题，不自动发送。不要为追问另调发卡工具。未开启时直接回复正文。用 Markdown 写步骤、代码块或表格。把同一指标的单位统一写在每个单元格中，便于本机画对比条。不要为追问再发一张独立卡片。

## 常用命令

图文画布和 Markdown 卡片默认常驻，可点 × 关闭。发卡时省略 `--duration`，仅在用户需要定时关闭时指定秒数（如 `--duration 120`）。内置 `--preview` 试映仍默认显示 10 秒。

### 1. Lightfield 桌面 HTML + SVG 画布（`render`）
```bash
# 查看内置慢速试映（0.1s 轮廓 → 1.1s 正文 → 2.3s 水纹与锦鲤 → 10s 自动收起）
lightfield-cli render --preview --slow

# 现场设计静态 HTML + 内联 SVG 直接渲染到桌面
cat <<'HTML' | lightfield-cli render --width 760 --height 320 --plain "控制面与数据面分离" --stdin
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
