# Lightfield · 桌面上的回答

> 脱离对话框的 macOS 原生桌面呈现层与通用 Agent Skill：为每次回答现场渲染 **静态 HTML + 内联 SVG 画布**、**原生 Markdown 备注卡**、**置顶 Markdown 便签**、**轻量气泡** 与 **屏幕标注**。

- **零依赖独立可用**：原生 Swift (`AppKit` + `QuartzCore` + `WebKit`)，首次调用自动按源码哈希编译缓存，**展示无需麦克风、录屏权限或 API Key**，空闲 5 分钟自动退出。
- **严格安全沙盒**：白名单 HTML/SVG 校验 + 非持久 `WKWebView` + `allowsContentJavaScript = false` + `CSP default-src 'none'; style-src 'unsafe-inline'`；禁止 `<script>`、事件处理器、外链、图片/iframe、`url()`/`data:`；文字超出预设高度时自动增高，超过屏幕可用空间时在正文内滚动。正文为空或横向溢出时回退纯文本。
- **渐进式呈现**：0.1s 出现画布轮廓 → 正文立即浮现可读 → WebKit 完成排版与 SVG 矢量入场，底部附原生渲染耗时条。
- **无缝接入 SkyDive**：支持交互画布的 [SkyDive](https://github.com/younfor/skydive) 在线时复用其浮层。旧版在线时，默认由独立宿主呈现画布，追问仍转发且不另外落盘。使用 `lightfield-cli status` 的 `canvas_mode` 查看画布路由。

## 快速安装（CLI + Universal Agent Skill）

```bash
git clone https://github.com/younfor/lightfield.git
cd lightfield
./install.sh
```

安装后自动配置：
- `~/.local/bin/lightfield-cli`
- `~/.agents/skills/lightfield`（并自动软链到已存在的 `~/.claude/skills/lightfield` 与 `~/.codex/skills/lightfield`）

图文画布和 Markdown 卡片默认常驻，点 × 关闭。需要定时关闭时加 `--duration 120`，画布底栏会在渲染耗时旁显示倒计时，Markdown 卡片单独显示倒计时。最后 5 秒变为橙色。打开画布追问时会取消自动关闭。内置 `render --preview` 试映默认显示 10 秒，加 `--duration 0` 可常驻。

## 不启动 SkyDive 也能追问

独立画布的麦克风和 Markdown 卡片的「语音对话」都会打开本机对话面板。只在主动开启语音时申请麦克风和语音识别权限。中文听写在本机完成，停顿后发送文字，可持续多轮。也可以直接打字。点「暂停听写」停止收音，点「结束对话」或按 Esc 同时丢弃尚未发送的队列。已投递的消息仍保留在 SuperA 中。

请保持本机 SuperA 可用。独立宿主通过个人版 `supera-cli` 的本机接口投递，默认从 `~/personal/skydive/pipeline_lab/skills/supera/scripts/supera-cli` 加载。其他安装位置可在启动宿主前设置 `LIGHTFIELD_SUPERA_CLI` 指向受信任的 Python 版脚本。非默认端口可设置 `SUPERA_PORT`。

从 SuperA 发卡会带上会话身份。命令行发卡会在首次追问时尝试匹配发卡终端，也可在子命令前明确传入 `--supera-session t1 --supera-created-at <毫秒时间戳>`。原会话不可用或未匹配时，为该卡新建一个会话，首次附上最多 2000 字卡片正文作为参考。后续沿用同一会话。投递结果不明时暂停，避免自动重发。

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
