# Lightfield · 桌面上的回答

这是 macOS 的本地展示层。双击 [Lightfield.app](build/Lightfield.app) 或运行 `./show` 看三个示例。拖动太阳、调整示例片长，或切到一句开场白。拖动下方点阵或按住 Option 拖动可挪位置，右上角 ×、底部收起或面板获得焦点时按 Esc 退出。新展示就绪后会请求关闭本应用上一个回答。

要在个人 Codex 里使用，可把本项目的「桌面问答」子目录选为新对话工作区。这个子目录有独立的回答偏好，取决于当前客户端是否加载目录指引并允许打开图形应用。它不会拦截其他对话，也不连接 SkyDive、麦克风、剪贴板或外部模型。

## 接收回答

在项目根目录运行，输入为 UTF-8，最多 4 MiB。show 在面板可见后返回。只通过标准输入传递展示内容。不得输入秘密或其他不适合出现在当前桌面上的信息。

```sh
printf '%s' '把提问放在开头，让观众先猜。' | ./show --text
echo '{"kind":"text","label":"脚本","title":"换一种开场","body":"先放结果，再讲过程。"}' | ./show --json
echo '{"kind":"bars","title":"片长对比","unit":"分钟","items":[{"label":"原片","value":12},{"label":"精剪","value":8}]}' | ./show --json
echo '<h1 style="font:56px Songti SC;color:#ffd59c">先给一个动作</h1><details><summary>怎么拍？</summary>手指停在快门上。</details>' | ./show --html
```

文本会自动选择紧凑或长文排版。条形图接受至多 50 个非负数，按最大值归一化。HTML 片段放在 872 × 430 的透明沙盒里，支持内联样式、内联 SVG、data 图片和 details。外部资源、脚本、弹窗和跳转受限。动态模拟由内置页面实现，示例时间线不读取或修改任何真实视频。演示树影假设地面水平、树直立、光线平行，影长等于树高除以太阳高度角的正切值。

## 构建和自测

使用本机 Swift、WebKit、Python 3 和 macOS 图形会话，运行 `./build.sh`。应用本地临时签名，无登录项、常驻服务或快捷键注册。

```sh
cd build
./Lightfield.app/Contents/MacOS/Lightfield --test
```

自测检查投影、时间分配、长短文、转义与图表比例，并在当前目录输出六张内置示例的 WebKit 快照。它只渲染应用自身内容。
