import AppKit
import WebKit

// Offline window only. No live bridge, account, clipboard or global input.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let card = Lightfield()
func check(_ ok: Bool, _ message: String) {
    if !ok { print("FAIL", message); exit(1) }
}
func after(_ seconds: Double, _ body: @escaping () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: body)
}
card.onReply = { _,_,_,_ in check(false, "unexpected send") }
card.onDisplay = { _ in
    let page = card.window.contentView!.subviews.compactMap { $0 as? WKWebView }.first!
    let input = card.footer.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSTextField }.first!
    func click() {
        let point = page.convert(NSPoint(x: 60, y: page.isFlipped ? 36 : page.bounds.height-36), to: nil)
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let e = NSEvent.mouseEvent(with:kind, location:point, modifierFlags:[], timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:card.window.windowNumber, context:nil, eventNumber:1, clickCount:1, pressure:1)!
            card.window.sendEvent(e)
        }
    }
    after(0.15) {
        click()
        after(0.3) {
            check(card.editingReply && input.stringValue == "哪一步最慢？", "visible text only, ready to edit")
            input.currentEditor()!.string = "我的草稿"
            click()
            after(0.25) {
                check(input.stringValue == "我的草稿", "draft retained")
                card.appendTurn(question:"先看结论", answer:"**完成**")
                after(0.3) {
                    let answer = """
                    ## 结果
                    |方式|延迟|混合|
                    |---|---|---|
                    |甲|20 ms|1 s|
                    |乙|80 ms|2 ms|
                    1. **加粗**
                    2. 查看代码
                    ```html
                    <script>bad()</script>
                    ```
                    """
                    card.appendTurn(question:"再比较一下", answer:answer)
                    after(0.4) {
                        page.evaluateJavaScript("""
                        (()=>{const blocks=document.querySelectorAll('.lf-thread details');
                        if (blocks.length!==2 || blocks[0].open || !blocks[1].open) return false;
                        const bars=blocks[1].querySelectorAll('td i');
                        blocks[0].querySelector('summary').click();
                        return blocks[0].open && bars.length===2 && bars[0].style.width==='25%' &&
                        document.querySelectorAll('ol li').length===2 &&
                        document.querySelector('pre').textContent==='<script>bad()</script>' &&
                        !document.querySelector('script') && document.querySelector('main').isConnected})()
                        """) { result, error in
                            check(result as? Bool == true, "folding, scales, code safety and same document")
                            check(card.currentCardText.contains(answer) && input.stringValue=="我的草稿", "original source retained")
                            print("PASS native suggestion, manual draft, structured turns, history, safe literal text")
                            card.dismiss()
                            exit(0)
                        }
                    }
                }
            }
        }
    }
}
let html = "<main style='padding:20px;background:#132536;color:white'><span data-lf-ask='hidden text'>哪一步最慢？</span></main>"
card.show(["html":html,"width":520,"height":100,"requestMs":0,"validationMs":0.0],duration:0,fallback:{exit(3)})
after(10) { check(false,"timeout") }
app.run()
