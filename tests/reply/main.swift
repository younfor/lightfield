// From the repo root, run on a Mac with an active desktop:
// dir=$(mktemp -d) && swiftc tests/reply/main.swift host/{PanelCore,TurnLayout,CardOrigin,Lightfield}.swift -o "$dir/reply" && "$dir/reply"
import AppKit
import WebKit

// No global events, real clipboard, model calls or external windows.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let card = Lightfield()
var sends = 0
func after(_ delay: Double, _ f: @escaping () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: f)
}
func clickReply() {
    let button = card.replyButton
    precondition(button.sendAction(button.action!, to: button.target))
}
func typeKey(_ text: String, _ code: UInt16) {
    for kind in [NSEvent.EventType.keyDown, .keyUp] {
        let event = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: card.window.windowNumber,
            context: nil, characters: text, charactersIgnoringModifiers: text,
            isARepeat: false, keyCode: code)!
        app.sendEvent(event)
    }
}
func check(_ condition: Bool, _ message: String) {
    if !condition { print("FAIL", message); exit(1) }
}
card.onReply = { mode, question, quote, _ in
    sends += 1
    check(mode == "sideask" && quote == "选区", "selected quote")
    check(question == "a测试", "first key and committed composition")
}
card.onDisplay = { _ in
    check(!card.window.isKeyWindow, "passive presentation")
    let page = card.window.contentView!.subviews.compactMap { $0 as? WKWebView }.first!
    let status = card.footer.subviews.compactMap { $0 as? NSTextField }.first!
    check(status.isSelectable, "status/error text is selectable")
    check(!card.countdownText.isEmpty, "countdown before reply")
    let input = card.footer.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSTextField }.first!
    check(!input.isHiddenOrHasHiddenAncestor && !card.editingReply, "default composer without focus")
    let point = input.convert(NSPoint(x: 20, y: input.bounds.midY), to: nil)
    func mouse(_ type: NSEvent.EventType, at loc: NSPoint = point) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: loc, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: card.window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    }
    app.postEvent(mouse(.leftMouseUp), atStart: true)
    card.window.sendEvent(mouse(.leftMouseDown))
    check(card.countdownText.isEmpty && status.isHidden, "timer pauses while editing")
    check(card.editingReply, "immediate keyboard focus")
    // Clicking back on canvas releases the reply editor so Cmd+C copies page text.
    let pagePoint = page.convert(NSPoint(x: 24, y: page.bounds.midY), to: nil)
    card.window.sendEvent(mouse(.leftMouseDown, at: pagePoint))
    card.window.sendEvent(mouse(.leftMouseUp, at: pagePoint))
    check(!card.editingReply && !(card.window.firstResponder is NSTextView), "canvas click releases reply editor")
    card.closeReplyBar()
    after(0.15) {
        check(card.window.isKeyWindow, "canvas click activates key window for Cmd+C")
        check(!card.editingReply, "late WebKit callback must not reopen editor")
        page.evaluateJavaScript("""
          const r=document.createRange(); r.selectNodeContents(document.querySelector('span'));
          const s=getSelection(); s.removeAllRanges(); s.addRange(r);
        """) { _,error in
            check(error == nil, "selection")
            clickReply()
            check(card.editingReply, "reopen")
            typeKey("a", 0)
            after(0.18) {
                guard let editor = card.window.firstResponder as? NSTextView else { exit(2) }
                check(editor.string == "a", "first key")
                let current = NSRange(location: NSNotFound, length: 0)
                editor.setMarkedText("ce", selectedRange: NSRange(location: 2, length: 0), replacementRange: current)
                check(editor.hasMarkedText(), "marked input")
                editor.insertText("测试", replacementRange: current)
                typeKey("\r", 36)
                after(0.12) {
                    check(sends == 1 && !card.editingReply && !input.isHiddenOrHasHiddenAncestor, "one submission")
                    check(!status.isHidden && status.stringValue.contains("正在发送") &&
                          card.footer.frame.maxY == page.frame.minY && card.countdownText.isEmpty,
                          "sent feedback remains inside attached footer")
                    clickReply()
                    after(0.12) {
                        typeKey("\u{1b}", 53)
                        after(0.12) {
                            check(card.active && !card.editingReply && sends == 1 && !input.isHiddenOrHasHiddenAncestor, "escape")
                            card.dismiss()
                            print("PASS focus, rapid close, selection, input, composition, return, escape")
                            exit(0)
                        }
                    }
                }
            }
        }
    }
}
after(0.05) {
    let html = "<div style='height:140px;background:#133046;color:white;padding:24px'>追问输入测试 · <span>选区</span></div>"
    _ = card.show(["html": html, "width": 520, "height": 150, "requestMs": 0,
                   "validationMs": 0.0], duration: 35) { exit(3) }
}
after(8) { exit(4) }
app.run()
