# Lightfield · 桌面上的回答

> 脱离对话框的 macOS 原生桌面呈现层与通用 Agent Skill：为每次回答现场渲染 **静态 HTML + 内联 SVG 画布**、**原生 Markdown 备注卡**、**置顶 Markdown 便签**、**轻量气泡** 与 **屏幕标注**。

- **零依赖独立可用**：原生 Swift (`AppKit` + `QuartzCore` + `WebKit`)，首次调用自动按源码哈希编译缓存，**零麦克风权限、零录屏权限、零 API Key**，空闲 5 分钟自动退出。
- **严格安全沙盒**：白名单 HTML/SVG 校验 + 非持久 `WKWebView` + `allowsContentJavaScript = false` + `CSP default-src 'none'; style-src 'unsafe-inline'`；禁止 `<script>`、事件处理器、外链、图片/iframe、`url()`/`data:`；正文溢出或为空时自动回退纯文本。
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

独立宿主的定时画布和 Markdown 卡片在右下方显示「N 秒后关闭」，最后 5 秒变为橙色。设为 `--duration 0` 或使用 `card --sticky` 可常驻。打开画布追问时会取消自动关闭。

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
cat <<'HTML' | lightfield-cli render --width 720 --height 300 --duration 18 --plain "回答直接在桌面成形" --stdin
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
