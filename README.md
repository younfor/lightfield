# Lightfield · 桌面上的回答

> 脱离对话框的 macOS 原生桌面呈现层与通用 Agent Skill：为每次回答现场渲染 **静态 HTML + 内联 SVG 画布**、**原生 Markdown 备注卡**、**置顶 Markdown 便签**、**轻量气泡** 与 **屏幕标注**。

- **零依赖独立可用**：原生 Swift (`AppKit` + `QuartzCore` + `WebKit`)，首次调用自动按源码哈希编译缓存，**展示无需麦克风、录屏权限或 API Key**，空闲 5 分钟自动退出。
- **严格安全沙盒**：白名单 HTML/SVG 校验 + 非持久 `WKWebView` + `allowsContentJavaScript = false` + `CSP default-src 'none'; style-src 'unsafe-inline'`；禁止 `<script>`、事件处理器、外链、图片/iframe、`url()`/`data:`；文字超出预设高度时自动增高，超过屏幕可用空间时在正文内滚动。正文为空或横向溢出时回退纯文本。
- **渐进式呈现**：0.1s 出现画布轮廓 → 正文立即浮现可读 → WebKit 完成排版与 SVG 矢量入场，完成后点顶栏时钟查看分阶段耗时。
- **原会话追问**。画布和卡片由 Lightfield 独立显示。即使 SkyDive 在线，打字、引用和语音追问也直接送到 SuperA。图文回复追加在原卡内，Markdown 卡原位更新。

## 快速安装（CLI + Universal Agent Skill）

```bash
git clone https://github.com/younfor/lightfield.git
cd lightfield
./install.sh
```

安装后自动配置：
- `~/.local/bin/lightfield-cli`
- `~/.agents/skills/lightfield`（并自动软链到已存在的 `~/.claude/skills/lightfield` 与 `~/.codex/skills/lightfield`）

图文画布和 Markdown 卡片默认常驻，点 × 关闭。需要定时关闭时加 `--duration 120`，画布底栏会在输入框上方显示倒计时，Markdown 卡片单独显示倒计时。最后 5 秒变为橙色。图文卡默认显示追问框，已知来源时显示会话名或编号。省略 `render --height` 时从 100 像素起按内容增高。弹出时不抢焦点，点输入框或按 ⌘K 开始追问才取消倒计时。按 Esc 退出编辑，输入框仍然可见。内置 `render --preview` 试映默认显示 10 秒，加 `--duration 0` 可常驻。

追问建议可用 `<span data-lf-ask>哪一步最慢？</span>` 表达。只读单行可见文字，点击预填，可编辑后回车发送，保留手动草稿。回复按标题、步骤、代码和表格排版。相同单位的非负数值按列最大值画条，百分比以 100% 为满格。上一轮自动折叠，点问题可回看。模型返回的 HTML 始终作为纯文本处理。

图文卡输入框右边的「连续图文」默认开启，点击「图文已开」可关闭。开启时，这张卡的文字和语音追问都会附加本轮排版偏好，可能增加输出用量。原会话直接给出简短正文，适合图解时再附一段名为 ```lightfield``` 的 Markdown 围栏。围栏内使用一个 div 根节点、闭合的 XHTML、内联 style 和可选的内联 SVG。图文会追加在原卡中，可展开历史。简单确认只回文字即可。斜杠命令不附加偏好。方案可使用 details 和 summary 收起次要说明，或用纯文字 span 加空的 data-lf-ask 属性预填追问。多项编号建议即使只返回 Markdown，也会在本机排成可展开的分项，点击「追问此项」引用该标题，不自动发送。不要为追问另调发卡工具。

## 不启动 SkyDive 也能追问

图文卡点顶栏麦克风即可在原卡听写，Markdown 卡点「语音对话」。默认关闭。首次成功开启后，本机会记住开关，新卡在权限有效时自动开始，中文听写停顿后自动发送到 SuperA。收起或关闭卡片只停本次收音。再次点麦克风，或在语音面板暂停听写、结束对话，即可关闭后续自动听写。试映不自动收音。

点「回到原会话」箭头可回到发卡来源。SuperA 需传会话 ID 和创建时间，通过本机网页定位，需支持会话链接的 SuperA 版本。独立 Codex 发卡时自动使用 `CODEX_THREAD_ID`。其他应用在子命令前传 `--source-url https://example.org/chat/42` 或设置 `LIGHTFIELD_SOURCE_URL`。只使用可信的原会话链接，勿附带凭据。跳转和追问独立，外部链接不会收到语音或追问。

请保持本机 SuperA 可用。独立宿主通过个人版 `supera-cli` 的本机接口投递，默认从 `~/personal/skydive/pipeline_lab/skills/supera/scripts/supera-cli` 加载。其他安装位置可在启动宿主前设置 `LIGHTFIELD_SUPERA_CLI` 指向受信任的 Python 版脚本。非默认端口可设置 `SUPERA_PORT`。

SuperA 发卡时传入会话身份。终端发卡时按进程父链和终端创建时间识别来源，不按标题或最近使用时间猜测。也可在子命令前传入 `--supera-session t1 --supera-created-at <毫秒时间戳>`。原会话不存在时，首次追问为这张卡新建会话，附上最多 2000 字原文，后续沿用。投递结果不明时停止，不自动重发。

### 文字选择和交互

顶栏贴合画布，纯色卡片直接沿用底色，渐变画面复用首帧采样。拖顶栏移动，直接拖选 HTML 正文或 SVG 文字。⌘C 复制选区，⌘K 引用追问。原生折叠和单击全选无需页面脚本。

```html
<details><summary>展开运行命令</summary><code data-lf-select>swift --version</code></details>
```

展开后超高的正文可滚动。自定义容器需要允许内容自然增高。带 `data-lf-select` 的元素单击整块选中，复制仍需 ⌘C。

## 常用用法

### 1. 慢速试映（轮廓 → 正文 → 水纹与锦鲤）
```bash
lightfield-cli render --preview --slow
```

### 2. 现场设计静态 HTML + 内联 SVG 直接上屏
```bash
cat <<'HTML' | lightfield-cli render --width 720 --height 300 --plain "回答直接在桌面成形" --stdin
<div style='height:300px;padding:36px 44px;border-radius:28px;color:#f9f4de;background:radial-gradient(ellipse at 90% 0%,#147779,#0d3f4e 50%,#0c2636 90%);overflow:hidden'>
  <div style='color:#9fe2d2;letter-spacing:3px;font-size:13px'>LIGHTFIELD</div>
  <div style='font:600 34px/1.35 PingFang SC;margin-top:18px'>{{answer}}</div>
  <svg width='620' height='90' viewBox='0 0 620 90' style='margin-top:16px'>
    <path d='M0 55 Q155 10 310 55 T620 45' fill='none' stroke='#89ead3' stroke-width='2.5'/>
    <circle cx='310' cy='55' r='8' fill='#ffc479'/>
  </svg>
</div>
HTML
```

### 3. 原生 Markdown 备注卡 / 置顶便签 / 气泡 / 标注
```bash
lightfield-cli card --title "排查结论" "### 根因\n- **状态**：\`200 OK\`\n- **下一步**：直接合入"
lightfield-cli note --preview "# 待办清单\n- [x] 独立仓库发布\n- [ ] 接入更多 Agent"
lightfield-cli toast "构建完成：**0** 个错误"
lightfield-cli clear --all
lightfield-cli status
```

## 交互式本地应用原型（`./show`）

仓库同时保留可交互版 macOS 本地原型（支持 Option 拖动、太阳阴影/时间线示例与 `桌面问答/` 工作区）：

```bash
./build.sh
./show
printf '%s' '把提问放在开头，让观众先猜。' | ./show --text
```

## 测试

```bash
python3 -m unittest discover -s tests -p 'test_*.py' -v
```
