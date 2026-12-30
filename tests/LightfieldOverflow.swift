import AppKit
import WebKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let card = Lightfield()
var index = 0
func check(_ ok: Bool, _ name: String) {
    if !ok { print("FAIL", index, name); exit(1) }
}
let cases = [
    ("height:150px;overflow:hidden", "", 3),
    ("max-height:150px;overflow:clip", "height:32px;overflow:hidden", 4),
    ("", "", 3),
    ("height:150px;overflow:hidden", "", 80),
    ("height:150px;overflow:hidden", "", 1),
    ("height:150px;display:flex;flex-direction:column;overflow:hidden", "overflow:hidden;flex:1", 6),
    ("height:150px;overflow:hidden", "height:0;overflow:hidden", 4)
]
func display() {
    let (outer, inner, rows) = cases[index]
    let text = Array(repeating: "自动排版测试 · 每一行都应该完整可见", count: rows).joined(separator:"<br>")
    let html = """
    <div style="background:linear-gradient(125deg,#11273c,#18314c);padding:14px;color:white;\(outer)">
    <div style="height:72px">内容高度测试</div>
    <div style="border:1px solid #5bbfff;padding:8px;line-height:24px;font-size:14px;\(inner)">\(text)<span> · 最后一行</span></div></div>
    """
    card.show(["html":html, "plain":"合成排版测试", "width":520, "height":150,
               "requestMs":0, "validationMs":0.0], duration:35, fallback:{ check(false,"fallback") })
}
card.onDisplay = { _ in
    let page = card.window.contentView!.subviews.compactMap { $0 as? WKWebView }.first!
    let frame = page.frame
    let area = card.window.screen!.visibleFrame
    check(card.footer.frame.maxY == frame.minY && card.topBar.frame.minY == frame.maxY, "chrome outside body")
    check(area.contains(card.window.frame), "window fits screen")
    let fills = (card.footer.layer as! CAGradientLayer).colors as! [CGColor]
    check(fills.allSatisfy { NSColor(cgColor:$0)!.usingColorSpace(.sRGB)!.redComponent < 0.25 }, "no text sampled")
    card.openReplyBar(quote:"测试")
    check(card.footer.frame.maxY == page.frame.minY && page.frame.height == frame.height &&
          area.contains(card.window.frame), "reply fits without covering text")
    card.closeReplyBar()
    card.minimize()
    card.restore()
    check(page.frame.size == frame.size && page.frame.minY == card.footer.frame.maxY, "restore fitted size")
    page.evaluateJavaScript("""
      (() => {
        const box=document.querySelector('div div:last-child'), last=document.querySelector('span');
        const root=document.body.firstElementChild;
        const scrollable=getComputedStyle(document.body).overflowY==='auto' ||
          getComputedStyle(document.documentElement).overflowY==='auto';
        window.scrollTo(0,document.documentElement.scrollHeight);
        return {last:last.getBoundingClientRect().bottom, height:innerHeight,
          box:box.getBoundingClientRect().bottom, card:root.getBoundingClientRect().bottom,
          scrolled:scrollY>0 && scrollable}
      })()
    """) { value, _ in
        guard let v=value as? [String:Any], let last=v["last"] as? Double, let height=v["height"] as? Double,
              let box=v["box"] as? Double, let edge=v["card"] as? Double else { exit(2) }
        print(index, "last", last, "box", box, "card", edge, "viewport", height)
        check(last < box && box + 10 <= edge && edge <= height + 1, "last line and padding fully visible")
        check((v["scrolled"] as? Bool) == (index == 3), "scroll only when screen is too small")
        if index == 4 { check(height == 150, "normal size unchanged") }
        card.dismiss()
        index += 1
        if index == cases.count { print("PASS overflow"); exit(0) }
        DispatchQueue.main.async { display() }
    }
}
display()
DispatchQueue.main.asyncAfter(deadline:.now()+18) {check(false,"timeout")}
app.run()
