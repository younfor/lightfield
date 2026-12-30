import AppKit
import WebKit

// Only in CARD_CHAT_CHECKS. Fake recognition and an isolated stdin fixture,
// no permission prompts, audio, network, clipboard, accounts or real conversations.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let card = Lightfield()
let chat = CardConversation()
func check(_ test: Bool, _ message: String) {
    if !test { print("FAIL", message); exit(1) }
}
func after(_ seconds: Double, _ callback: @escaping () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: callback)
}
func open() {
    chat.open(parent: card.window, anchor: card.window.frame, text: card.currentCardText, startVoice: false)
    chat.testVoice.simulateStart()
}
card.onVoice = open
card.connectReplies(to: chat)
card.onDisplay = { _ in
    check(!chat.listening && !chat.isOpen, "passive presentation")
    check(!card.voiceButton.isHidden && card.voiceButton.frame.maxX < card.replyButton.frame.minX, "voice button")
    let original = card.window.contentView!.subviews.compactMap { $0 as? WKWebView }.first!
    check(!card.visualTurns, "opt in per card")
    card.visualButton.performClick(nil)
    check(card.visualTurns && !chat.isOpen, "toggle without sending or listening")
    card.voiceButton.performClick(nil)
    check(chat.isOpen && chat.listening, "explicit start")
    chat.testVoice.receive("第", final: false)
    chat.testVoice.receive("第一句", final: false)
    after(1.7) {
        check(chat.testTranscript.contains("答复一"), "pause auto-send")
        check(chat.listening, "continuous listening")
        let input = card.footer.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSTextField }.first!
        check(input.placeholderAttributedString?.string == "追问 t1…", "updated destination after binding")
        chat.testVoice.receive("第二句", final: true)
        after(0.7) {
            check(chat.testTranscript.contains("答复二"), "bound second turn")
            check(card.currentCardText.contains("答复一") && card.currentCardText.contains("答复二"),
                  "voice replies rendered in card")
            original.evaluateJavaScript("""
            (()=>{const turns=document.querySelectorAll('.lf-thread>details');
            return turns.length===2 && !turns[0].open && turns[0].querySelector('svg rect')!==null &&
              turns[1].open && turns[1].innerText.includes('新构图')})()
            """) { value, _ in
                check(value as? Bool == true,"two distinct visual answers in one page")
            }
            card.visualButton.performClick(nil)
            check(!card.visualTurns, "plain mode restored")
            chat.testVoice.receive("不能发送", final: false)
            let end = chat.window.contentView!.subviews.compactMap { $0 as? NSButton }.first { $0.title == "结束对话" }
            end?.performClick(nil)
            check(!chat.listening && !chat.isOpen && card.active, "stop and keep card")
            chat.testVoice.receive("迟到的识别结果", final: true)
            after(1.35) {
                check(!chat.testTranscript.contains("不能发送") && !chat.testTranscript.contains("迟到"), "discard stale voice")
                card.onReply?("sideask", "第三句", "引用", card.currentCardText)
                check(!chat.isOpen, "inline reply must not open a chat window")
                after(0.8) {
                    check(card.currentCardText.contains("答复三"), "inline answer")
                    original.evaluateJavaScript("document.body.innerText.includes('答复三') && !document.querySelector('script')") { value, _ in
                        check(value as? Bool == true && original.window === card.window, "same page with literal reply")
                        finish()
                    }
                }
            }
        }
    }
}
func finish() {
    open()
    card.minimize()
    check(!chat.listening && !chat.isOpen, "minimize stops voice")
    card.restore()
    open()
    card.dismiss()
    check(!chat.listening && !chat.isOpen, "dismiss stops voice")
    print("PASS two turns, pause, manual close, stale callback, minimize, dismiss")
    exit(0)
}
after(0.05) {
    card.show(["html":"<div style='height:140px;background:#102131;color:white;padding:24px'>Lightfield · 离线对话测试</div>",
               "width":530, "height":140, "requestMs":0, "validationMs":0.0],
              duration:0, fallback:{exit(3)})
}
after(12) {exit(4)}
app.run()
