import AppKit
import WebKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let card = Lightfield()
let cases = [("#101829", "#f5f7fc", 740), ("#fff6e4", "#362a23", 240),
             ("linear-gradient(90deg,#11273c,#135451)", "white", 640),
             ("linear-gradient(180deg,#11273c,#135451)", "white", 700),
             ("", "#e8eef5", 640)]
var index = 0
func check(_ ok: Bool, _ name: String) {
    if !ok { print("FAIL", name); exit(1) }
}
func display() {
    let (background, ink, width) = cases[index]
    let bgStyle = background.isEmpty ? "" : "background:\(background);"
    let html = """
    <div style="\(bgStyle)color:\(ink);height:154px;padding:14px 20px;border-radius:16px">
    <div style="font:600 23px/1.6 'PingFang SC'">一张完整的画布</div>
    <div style="font:14px/1.7 'PingFang SC';opacity:.78;margin-top:6px">拖动顶栏移动，选中文字后按 ⌘C 复制。</div>
    <div style="margin-top:15px;width:70%;height:4px;background:#4fc8ac;border-radius:2px"></div></div>
    """
    card.show(["origin":index == 0 ? ["id":"t7","title":"SkyDive"] : [:], "html":html, "plain":"一张完整的画布", "width":width, "height":index == 0 ? 238 : 154, "requestMs":0, "validationMs":0.0],
              duration:index == 2 ? 0 : 35, fallback:{ check(false, "fallback") })
}
card.onDisplay = { _ in
    let root = card.window.contentView!
    let page = root.subviews.compactMap { $0 as? WKWebView }.first!
    let bar = card.topBar
    let layer = bar.layer as! CAGradientLayer
    let footer = card.footer
    let fields = footer.subviews.compactMap { $0 as? NSTextField }
    let label = fields[0], timer = fields[1]
    check(timer.isHidden == (index == 2), "timer visibility")
    check(index == 2 || timer.stringValue.hasSuffix("秒后关闭"), "countdown")
    check(card.phaseButton.toolTip?.contains("WebKit 排版") == true, "all phases available")
    check(!label.frame.intersects(timer.frame) && label.frame.midY == timer.frame.midY, "one row")
    check(footer.bounds.contains(label.frame) && footer.bounds.contains(timer.frame), "fields inside footer")
    let input = footer.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSTextField }.first!
    let composer = input.superview!
    check(!card.editingReply && !input.isHiddenOrHasHiddenAncestor, "visible before first click")
    check(input.placeholderAttributedString?.string == (index == 0 ? "追问 SkyDive…" : "继续追问…"), "source resets")
    let title = bar.subviews.compactMap { $0 as? NSTextField }.first!
    if index == 0 {
        check(title.stringValue == "SuperA · SkyDive", "source label")
        card.phaseButton.performClick(nil)
        check(NSApp.windows.contains { $0.isVisible && $0 !== card.window && $0.contentView != nil }, "popover visible")
        card.phaseButton.performClick(nil)
        card.showSource(["id":"t8"])
        check(input.placeholderAttributedString?.string == "追问 t8…", "rebound source")
    }
    check(label.isHidden == timer.isHidden, "no persistent timing row")
    let fills = (footer.layer as! CAGradientLayer).colors as! [CGColor]
    let bottom = NSColor(cgColor: fills.first!)!.usingColorSpace(.sRGB)!
    if index == 3 {
        check(bottom.greenComponent > 0.28, "vertical gradient sampled at bottom")
    } else if index < 2 {
        check(abs(bottom.blueComponent * 255 - (index == 1 ? 228 : 41)) < 1, "footer fill")
    } else if index == 4 {
        check(abs(bottom.blueComponent * 255 - 41) < 1, "default solid backing when background omitted")
    }
    check((label.textColor!.usingColorSpace(.sRGB)!.redComponent < 0.5) == (index == 1), "footer contrast")
    func verify() {
        check(!composer.isHidden && footer.bounds.contains(composer.frame), "composer inside footer")
        check(label.isHidden || label.frame.minY >= composer.frame.maxY, "status above composer")
        check(composer.bounds.contains(input.frame), "input bounds")
        check(composer.bounds.contains(card.visualButton.frame) &&
              !input.frame.intersects(card.visualButton.frame), "visual mode fits")
        check(!footer.isHidden && footer.frame.minY == 0, "footer visible")
        check(footer.frame.maxY == page.frame.minY && footer.frame.minX == page.frame.minX &&
              footer.frame.width == page.frame.width && footer.frame.width == root.bounds.width, "footer flush")
        check(footer.layer?.maskedCorners == [.layerMinXMinYCorner, .layerMaxXMinYCorner], "footer corners")
        check(bar.frame.minY == page.frame.maxY && bar.frame.width == page.frame.width, "flush")
        check(!bar.frame.intersects(page.frame), "no overlap")
        check(layer.maskedCorners == [.layerMinXMaxYCorner, .layerMaxXMaxYCorner], "corners")
        let colors = layer.colors as! [CGColor]
        check(colors.count == ((index == 2 || index == 3) ? 9 : 2), "solid or sampled top edge")
        let first = NSColor(cgColor: colors.first!)!.usingColorSpace(.sRGB)!
        if index == 2 {
            let last = NSColor(cgColor: colors.last!)!.usingColorSpace(.sRGB)!
            check(last.greenComponent > first.greenComponent + 0.08, "gradient")
        } else if index < 2 {
            check(abs(first.blueComponent * 255 - (index == 1 ? 228 : 41)) < 1, "exact solid")
        } else if index == 4 {
            check(abs(first.blueComponent * 255 - 41) < 1, "default solid top bar")
        }
        let tint = card.closeButton.contentTintColor!.usingColorSpace(.sRGB)!
        check((tint.redComponent < 0.5) == (index == 1), "contrast")
        for button in [card.phaseButton,card.replyButton,card.copyButton,card.minimizeButton,card.closeButton] {
            check(bar.bounds.contains(button.frame) && !button.isHidden, "button bounds")
            check(root.hitTest(bar.convert(NSPoint(x:button.frame.midX,y:button.frame.midY),to:root)) === button, "button hit")
        }
        check(root.hitTest(bar.convert(NSPoint(x:46,y:15),to:root)) === bar, "drag")
    }
    verify()
    card.minimize()
    check(card.minimized && footer.isHidden && layer.maskedCorners.rawValue == 15 && page.isHidden, "pill")
    card.restore()
    check(timer.isHidden && label.isHidden, "no stale timer after restoring")
    verify()
    card.openReplyBar(quote:"")
    check(label.isHidden && timer.isHidden && footer.frame.height == 58, "inline reply")
    verify()
    card.openReplyBar(quote:"引用")
    check(footer.frame.height == 88, "inline quote")
    verify()
    card.closeReplyBar()
    verify()
    check(label.isHidden && footer.frame.height == 58, "restored footer")
    page.evaluateJavaScript("""
      (()=>{const el=document.body.firstElementChild;
      const bg=getComputedStyle(el).backgroundColor;
      return Math.abs(el.getBoundingClientRect().bottom-innerHeight)<1 &&
        getComputedStyle(el).borderBottomRightRadius==='0px' &&
        (bg!=='rgba(0, 0, 0, 0)' || getComputedStyle(el).backgroundImage!=='none')})()
    """) { value, _ in
        check(value as? Bool == true, "no transparent gap or body")
        print("PASS",index)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25) {
            card.dismiss()
            index += 1
            if index == cases.count {exit(0)}
            display()
        }
    }
}
display()
DispatchQueue.main.asyncAfter(deadline:.now()+12) {check(false,"timeout")}
app.run()
