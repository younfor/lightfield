import AppKit
import WebKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let card = Lightfield()
let cases = [("#101829", "#f5f7fc", 740), ("#fff6e4", "#362a23", 240),
             ("linear-gradient(90deg,#11273c,#135451)", "white", 640)]
var index = 0
func check(_ ok: Bool, _ name: String) {
    if !ok { print("FAIL", name); exit(1) }
}
func display() {
    let (background, ink, width) = cases[index]
    let html = """
    <div style="background:\(background);color:\(ink);height:154px;padding:14px 20px;border-radius:16px">
    <div style="font:600 23px/1.6 'PingFang SC'">一张完整的画布</div>
    <div style="font:14px/1.7 'PingFang SC';opacity:.78;margin-top:6px">拖动顶栏移动，选中文字后按 ⌘C 复制。</div>
    <div style="margin-top:15px;width:70%;height:4px;background:#4fc8ac;border-radius:2px"></div></div>
    """
    card.show(["html":html, "plain":"一张完整的画布", "width":width, "height":154, "requestMs":0, "validationMs":0.0],
              duration:0, fallback:{ check(false, "fallback") })
}
card.onDisplay = { _ in
    let root = card.window.contentView!
    let page = root.subviews.compactMap { $0 as? WKWebView }.first!
    let bar = card.topBar
    let layer = bar.layer as! CAGradientLayer
    func verify() {
        check(bar.frame.minY == page.frame.maxY && bar.frame.width == page.frame.width, "flush")
        check(!bar.frame.intersects(page.frame), "no overlap")
        check(layer.maskedCorners == [.layerMinXMaxYCorner, .layerMaxXMaxYCorner], "corners")
        let colors = layer.colors as! [CGColor]
        check(colors.count == (index == 2 ? 9 : 2), "solid or sampled top edge")
        let first = NSColor(cgColor: colors.first!)!.usingColorSpace(.sRGB)!
        if index == 2 {
            let last = NSColor(cgColor: colors.last!)!.usingColorSpace(.sRGB)!
            check(last.greenComponent > first.greenComponent + 0.08, "gradient")
        } else {
            check(abs(first.blueComponent * 255 - (index == 1 ? 228 : 41)) < 1, "exact solid")
        }
        let tint = card.closeButton.contentTintColor!.usingColorSpace(.sRGB)!
        check((tint.redComponent < 0.5) == (index == 1), "contrast")
        for button in [card.replyButton,card.copyButton,card.minimizeButton,card.closeButton] {
            check(bar.bounds.contains(button.frame) && !button.isHidden, "button bounds")
            check(root.hitTest(bar.convert(NSPoint(x:button.frame.midX,y:button.frame.midY),to:root)) === button, "button hit")
        }
        check(root.hitTest(bar.convert(NSPoint(x:46,y:15),to:root)) === bar, "drag")
    }
    verify()
    card.minimize()
    check(card.minimized && layer.maskedCorners.rawValue == 15 && page.isHidden, "pill")
    card.restore()
    verify()
    card.openReplyBar(quote:"")
    verify()
    card.closeReplyBar()
    verify()
    print("PASS",index)
    DispatchQueue.main.asyncAfter(deadline:.now()+0.25) {
        card.dismiss()
        index += 1
        if index == cases.count {exit(0)}
        display()
    }
}
display()
DispatchQueue.main.asyncAfter(deadline:.now()+12) {check(false,"timeout")}
app.run()
