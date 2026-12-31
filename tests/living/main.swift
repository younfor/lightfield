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
    func click(_ x: CGFloat = 60, _ y: CGFloat = 36) {
        let point = page.convert(NSPoint(x: x, y: page.isFlipped ? y : page.bounds.height-y), to: nil)
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let e = NSEvent.mouseEvent(with:kind, location:point, modifierFlags:[], timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:card.window.windowNumber, context:nil, eventNumber:1, clickCount:1, pressure:1)!
            card.window.sendEvent(e)
        }
    }
    func checkProposals() {
        let answer = """
        ## 推荐方案
        1. **检查 <code>**
           - 看 [demo.py](file:///tmp/demo.py)。
           - 保留所有说明。
        2. **保留引用**
           - 第二项说明。
        最后一段也要显示。
        """
        card.appendTurn(question:"具体怎么做", answer:answer)
        after(0.35) {
            page.evaluateJavaScript("""
            (()=>{const grid=document.querySelector('.lf-grid');
            if(!grid || grid.children.length!==2 || grid.scrollWidth>grid.clientWidth+1) return [];
            const first=grid.firstElementChild;
            first.querySelector('summary').click();
            const next=grid.lastElementChild;
            if (!first.querySelector('details').open || !first.innerText.includes('保留所有说明') ||
                first.innerText.includes('file:///tmp') || !grid.nextElementSibling.innerText.includes('最后一段') ||
                next.offsetTop<=first.offsetTop) return [];
            const chip=next.querySelector('[data-lf-ask]');
            chip.scrollIntoView({block:'center'});
            const r=chip.getBoundingClientRect();
            return [r.x+r.width/2,r.bottom-6]})()
            """) { value, _ in
                guard let point = value as? [NSNumber], point.count == 2 else { check(false,"proposal layout"); return }
                click(CGFloat(point[0].doubleValue), CGFloat(point[1].doubleValue))
                after(0.3) {
                    check(input.stringValue=="我的草稿" && card.editingReply, "quoted chip keeps draft")
                    let chips = input.superview!.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSTextField }
                    check(chips.contains { $0.stringValue=="「保留引用」" }, "quoted exact topic")
                    print("PASS responsive disclosure, local file label and item-specific quote")
                    card.dismiss()
                    exit(0)
                }
            }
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
                            checkProposals()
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
