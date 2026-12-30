import AppKit
import WebKit

// Only in CARD_CHAT_CHECKS. Fake recognition and an isolated stdin fixture,
// no permission prompts, audio, network, clipboard, accounts or real conversations.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let card = Lightfield()
let chat = CardConversation()
let suite = "Lightfield.Test." + UUID().uuidString
chat.preferences = UserDefaults(suiteName: suite)
let link = "codex://threads/12345678-1234-1234-1234-123456789abc"
let thread = String(link.suffix(36))
for url in ["claude://code/continue?session=local_" + thread, "claude://claude.ai/chat/" + thread] {
    check(CardOrigin(source:[:], link:url)?.url?.absoluteString == url, "Claude original session")
}
for url in ["claude://code/continue?session=last","claude://code/new","antigravity://open?prompt=bad"] {
    check(CardOrigin(source:[:], link:url) == nil, "reject non-session link")
}
let agy = CardOrigin(source:[:], link:nil, native:["kind":"app","client":"antigravity","session":thread])
check(agy?.name == "Antigravity" && agy?.url == nil, "native Antigravity target")
check(CardOrigin.matches("conversation-" + thread, id:thread), "exact conversation control")
check(!CardOrigin.matches("close-" + thread, id:thread), "never press an unrelated control")
check(CardOrigin(source:[:], link:nil, native:["kind":"app","client":"other"]) == nil, "unknown bundle")
let local = CardOrigin(source: ["id":"t2", "createdAt":57, "port":43181], link:nil)
check(local?.url?.absoluteString == "http://127.0.0.1:43181/#session=t2&createdAt=57", "local identity")
check(CardOrigin(source:["id":"t2"], link:nil) == nil, "no guesses")
for url in ["javascript:alert(1)", "file:///tmp", "codex://threads/new", link + "?q=bad", "https://a:b@example.org"] {
    check(CardOrigin(source:[:], link:url) == nil, "untrusted jump")
}
check(CardOrigin(source:[:], link:"https://example.org/thread/3")?.name == "example.org", "external https")

func check(_ test: Bool, _ message: String) {
    if !test { print("FAIL", message); exit(1) }
}
func after(_ seconds: Double, _ callback: @escaping () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: callback)
}
func open() {
    chat.open(parent: card.window, anchor: card.window.frame, text: card.currentCardText, startVoice: true)
}
card.onVoice = open
card.connectReplies(to: chat)
card.onDisplay = { _ in
    check(!chat.listening && !chat.isOpen, "passive presentation")
    check(!card.voiceButton.isHidden && card.voiceButton.frame.maxX < card.replyButton.frame.minX, "voice button")
    let original = card.window.contentView!.subviews.compactMap { $0 as? WKWebView }.first!
    check(card.visualTurns && !chat.isOpen, "toggle without sending or listening")
    check(!card.originButton.isHidden && card.originButton.frame.maxX < card.phaseButton.frame.minX, "origin before clock")
    chat.testVoice.testAuthorized = false
    card.voiceButton.performClick(nil)
    check(!chat.voiceEnabled && !chat.listening, "failed permission never opts in")
    chat.testVoice.testAuthorized = true
    card.voiceButton.performClick(nil)
    check(chat.voiceEnabled, "explicit opt in")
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
            check(!chat.voiceEnabled && !chat.listening && !chat.isOpen && card.active, "stop and keep card")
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
    card.onVoice = { chat.toggleInline(text: card.currentCardText) }
    card.voiceButton.performClick(nil)
    check(chat.voiceEnabled && chat.listening && !chat.isOpen, "inline voice")
    var jumps: [String] = []
    card.openOrigin = { url in jumps.append(url.absoluteString); return jumps.count > 1 }
    card.originButton.performClick(nil)
    check(!card.minimized, "failed jump keeps card")
    card.originButton.performClick(nil)
    check(jumps == [link, link] && card.minimized, "reply rebind never overwrites original")
    check(chat.voiceEnabled, "minimize retains preference")
    check(!chat.listening && !chat.isOpen, "minimize stops voice")
    card.restore()
    chat.toggleInline(text: "new", automatic: true)
    check(chat.listening && !chat.isOpen, "resume without focus")
    card.dismiss()
    check(!chat.listening && !chat.isOpen, "dismiss stops voice")
    let next = CardConversation()
    next.preferences = UserDefaults(suiteName: suite)
    next.testVoice.testAuthorized = false
    next.toggleInline(text: "new", automatic: true)
    check(next.voiceEnabled && !next.listening, "auto resume requires existing grants")
    next.testVoice.testAuthorized = true
    next.toggleInline(text: "new", automatic: true)
    check(next.listening, "new instance resumed")
    next.toggleInline(text: "new")
    check(!next.listening && !chat.voiceEnabled, "manual opt out shared")
    next.toggleInline(text: "new", automatic: true)
    check(!next.listening, "disabled stays off")
    chat.preferences?.removePersistentDomain(forName: suite)
    print("PASS two turns, pause, manual close, stale callback, minimize, dismiss")
    exit(0)
}
after(0.05) {
    card.show(["sourceURL":link, "html":"<div style='height:140px;background:#102131;color:white;padding:24px'>Lightfield · 离线对话测试</div>",
               "width":530, "height":140, "requestMs":0, "validationMs":0.0],
              duration:0, fallback:{exit(3)})
}
after(12) {exit(4)}
app.run()
