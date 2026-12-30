import AppKit

/// One short-lived conversation per displayed card. Only the binding survives
/// closing the conversation. No audio, drafts or replies are written to disk.
final class CardConversation: NSObject, NSTextFieldDelegate {
    let window = Panel("Lightfield · 卡片对话", size: NSSize(width: 430, height: 174))
    private let heading = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let field = NSTextField()
    private let transcript = NSTextView()
    let jumpButton = NSButton()
    private let microphone = NSButton()
    private let voice = CardDictation()
    #if CARD_CHAT_CHECKS
    var testVoice: CardDictation { voice }
    var testTranscript: String { transcript.string }
    #endif
    // Only the host's normal socket supplies a persistent preference. Tests
    // and isolated hosts never inherit permission to resume from another host.
    var preferences: UserDefaults?
    var voiceEnabled: Bool { preferences?.bool(forKey: "resumeCardVoice") == true }
    var canResume: Bool { voiceEnabled && voice.authorized }
    var onVoiceChange: ((Bool, String) -> Void)?
    private var inline = false
    private var source: [String: Any] = [:]
    private var context = ""
    private var pending: [[String: Any]] = []
    private var worker: Process?
    private var generation = 0
    private var speaking = ""
    var listening: Bool { voice.active }
    var isOpen: Bool { window.isVisible }
    var onFinish: (() -> Void)?
    var onAnswer: ((String, String, [Any]?) -> Void)?
    var useVisuals: (() -> Bool)?
    var onSource: (([String: Any]) -> Void)?
    var onStatus: ((String?) -> Void)?

    override init() {
        super.init()
        window.becomesKeyOnlyIfNeeded = false
        let root = window.contentView!
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(srgbRed: 0.062, green: 0.10, blue: 0.16, alpha: 0.99).cgColor
        root.layer?.cornerRadius = 16
        root.layer?.borderWidth = 1
        root.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        heading.font = .systemFont(ofSize: 12, weight: .semibold)
        heading.frame = NSRect(x: 15, y: 144, width: 242, height: 18)
        root.addSubview(heading)
        let end = NSButton(title: "结束对话", target: self, action: #selector(endConversation))
        end.frame = NSRect(x: 329, y: 138, width: 90, height: 28)
        end.bezelStyle = .rounded
        end.keyEquivalent = "\u{1b}"
        root.addSubview(end)
        jumpButton.isHidden = true
        jumpButton.image = NSImage(systemSymbolName: "arrow.up.forward.square", accessibilityDescription: "回到原会话")
        jumpButton.frame = NSRect(x: 292, y: 138, width: 32, height: 28)
        root.addSubview(jumpButton)
        let scroll = NSScrollView(frame: NSRect(x: 14, y: 66, width: 402, height: 66))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        transcript.isEditable = false
        transcript.drawsBackground = false
        transcript.frame = scroll.bounds
        transcript.isVerticallyResizable = true
        transcript.autoresizingMask = [.width]
        transcript.textContainer?.widthTracksTextView = true
        scroll.documentView = transcript
        root.addSubview(scroll)
        status.frame = NSRect(x: 15, y: 42, width: 400, height: 18)
        status.font = .systemFont(ofSize: 12)
        status.lineBreakMode = .byTruncatingHead
        root.addSubview(status)
        field.placeholderString = "输入追问，回车发送"
        field.frame = NSRect(x: 14, y: 10, width: 288, height: 26)
        field.bezelStyle = .roundedBezel
        field.target = self
        field.delegate = self
        field.action = #selector(sendTyped)
        root.addSubview(field)
        microphone.frame = NSRect(x: 305, y: 9, width: 114, height: 28)
        microphone.bezelStyle = .rounded
        microphone.target = self
        microphone.action = #selector(toggleVoice)
        root.addSubview(microphone)
        voice.onReady = { [weak self] in
            guard let self else { return }
            if !self.voiceEnabled { self.preferences?.set(true, forKey: "resumeCardVoice") }
            self.refresh()
        }
        voice.onText = { [weak self] text in
            guard let self else { return }
            self.speaking = ""
            self.enqueue(text, inlineCard: self.inline ? self.context : nil)
        }
        voice.onPartial = { [weak self] text in self?.speaking = text; self?.refresh() }
        voice.onError = { [weak self] error in self?.speaking = ""; self?.refresh(error); self?.onStatus?(error) }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(close),
            name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                      NSWorkspace.screensDidSleepNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(close),
                                                              name: event, object: nil)
        }
    }

    func bind(_ origin: [String: Any]?) {
        close()
        source = origin ?? [:]
        transcript.string = ""
    }

    func toggleInline(text: String, automatic: Bool = false) {
        if automatic && (!canResume || listening) { return }
        if !listening && worker == nil { onStatus?(nil) }
        context = String(text.prefix(2000))
        inline = true
        setVoice(!listening, automatic: automatic)
    }

    func open(parent: NSWindow, anchor: NSRect, text: String, startVoice: Bool, automatic: Bool = false) {
        inline = false
        context = String(text.prefix(2000))
        let area = parent.screen?.visibleFrame ?? NSScreen.main!.visibleFrame
        let size = window.frame.size
        let below = anchor.minY - size.height - 6
        let y = below >= area.minY ? below : min(area.maxY - size.height, anchor.maxY + 6)
        window.setFrameOrigin(NSPoint(x: max(area.minX, min(area.maxX-size.width, anchor.midX-size.width/2)),
                                      y: max(area.minY, y)))
        if window.parent !== parent {
            window.parent?.removeChildWindow(window)
            window.level = parent.level
            parent.addChildWindow(window, ordered: .above)
        }
        if transcript.string.isEmpty {
            append("SuperA", source["id"] == nil && source["parents"] == nil ? "第一次发送将新建会话，并附上这张卡的内容。" :
                   "优先回到发卡会话。原会话已结束时，为这张卡新建会话。")
        }
        refresh()
        if automatic {
            window.orderFrontRegardless()
        } else {
            if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(field)
        }
        if startVoice && !voice.active { setVoice(true, automatic: automatic) }
    }

    @objc private func endConversation() {
        preferences?.set(false, forKey: "resumeCardVoice")
        close()
    }

    @objc func close() {
        inline = false
        onVoiceChange?(false, "")
        generation += 1
        voice.stop()
        speaking = ""
        pending.removeAll()
        if let worker, worker.isRunning {
            worker.terminate()
            append("提示", "对话已结束，已投递的问题仍可在 SuperA 中查看。")
        }
        worker = nil
        field.stringValue = ""
        window.parent?.removeChildWindow(window)
        window.orderOut(nil)
        onFinish?()
    }

    func suspendVoice() {
        voice.stop()
        speaking = ""
        refresh()
    }

    @objc private func toggleVoice() {
        setVoice(!listening)
    }

    private func setVoice(_ enabled: Bool, automatic: Bool = false) {
        if !enabled {
            preferences?.set(false, forKey: "resumeCardVoice")
            suspendVoice()
        } else {
            voice.start(automatic: automatic)
            if voice.active { refresh() }
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard command == #selector(NSResponder.cancelOperation(_:)) else { return false }
        endConversation()
        return true
    }

    @objc private func sendTyped() {
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        field.stringValue = ""
        enqueue(text)
    }

    private func append(_ label: String, _ text: String) {
        let storage = transcript.textStorage!
        storage.append(NSAttributedString(string: label + "   ", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.systemMint]))
        storage.append(NSAttributedString(string: text + "\n", attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white]))
        transcript.scrollToEndOfDocument(nil)
    }

    private func refresh(_ notice: String? = nil) {
        onVoiceChange?(listening, speaking)
        heading.stringValue = voice.active ? "●  正在听 · 停顿后自动发送" : "Lightfield   /   SuperA"
        heading.textColor = voice.active ? .systemMint : .white
        microphone.title = voice.active ? "暂停听写" : "开始语音"
        status.textColor = notice == nil ? .lightGray : .systemOrange
        status.stringValue = notice ?? (!speaking.isEmpty ? speaking : worker != nil ?
            "等待回复" + (pending.isEmpty ? "…" : " · 另有 \(pending.count) 条待发") :
            voice.active ? "请说话 · 结束对话或 Esc 停止" : "麦克风已关闭")
    }

    func enqueue(_ text: String, quote: String = "", inlineCard: String? = nil) {
        guard isOpen || inlineCard != nil else { return }
        if let inlineCard { context = String(inlineCard.prefix(2000)) }
        guard pending.count < 4 else {
            voice.stop()
            refresh("待发消息过多，听写已暂停")
            onStatus?("待发消息过多，本条未发送")
            return
        }
        onStatus?(worker == nil ? "正在发送…" : "等待上一条回复…")
        append("你", text)
        pending.append(["question":text, "quote":quote, "visual":useVisuals?() ?? false])
        startNext()
    }

    private func startNext() {
        guard worker == nil, !pending.isEmpty else { refresh(); return }
        var payload: [String: Any] = pending.removeFirst()
        let question = payload["question"] as? String ?? ""
        payload["source"] = source
        payload["card"] = context
        let process = Process(), input = Pipe(), output = Pipe()
        let env = ProcessInfo.processInfo.environment
        guard let bridge = env["LIGHTFIELD_CARD_BRIDGE"],
              let data = try? JSONSerialization.data(withJSONObject: payload) else {
            fail("找不到卡片会话组件"); return
        }
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-IBu", bridge]
        process.environment = env.filter { ["HOME","PATH","TMPDIR","LANG","LIGHTFIELD_SUPERA_CLI","SUPERA_PORT"].contains($0.key) }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { fail("无法启动 SuperA CLI"); return }
        worker = process
        refresh()
        let token = generation
        DispatchQueue.global(qos: .userInitiated).async {
            try? input.fileHandleForWriting.write(contentsOf: data)
            try? input.fileHandleForWriting.close()
            var buffer = Data()
            while true {
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let end = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[..<end])
                    buffer.removeSubrange(...end)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.generation == token, self.worker === process,
                              let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
                        if let binding = event["source"] as? [String: Any] {
                            self.source = binding
                            self.onSource?(binding)
                        }
                        if let answer = event["answer"] as? String {
                            self.append("SuperA", answer)
                            self.onAnswer?(question, answer, event["visual"] as? [Any])
                            self.worker = nil
                            self.startNext()
                        } else if let error = event["error"] as? String {
                            self.fail(error)
                        } else if event["sent"] as? Bool == true {
                            self.status.stringValue = "已发送 · 等待 SuperA 回复…"
                            self.onStatus?("已发送 · 等待回复…")
                        }
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token, self.worker === process else { return }
                self.fail("无法核对结果，请查看 SuperA")
            }
        }
    }

    private func fail(_ message: String) {
        voice.stop()
        worker = nil
        pending.removeAll()
        speaking = ""
        onStatus?(message)
        append("提示", message)
        refresh("已暂停 · 未自动重发")
    }
}

extension Lightfield {
    func connectReplies(to chat: CardConversation) {
        onReply = { [weak self, weak chat] _, question, quote, card in
            self?.holdForConversation()
            chat?.enqueue(question, quote: quote, inlineCard: card)
        }
        chat.onVoiceChange = { [weak self] active, partial in self?.showVoice(active, partial) }
        chat.onSource = { [weak self] source in self?.showSource(source) }
        chat.onStatus = { [weak self] message in self?.setTurnStatus(message) }
        chat.useVisuals = { [weak self] in self?.visualTurns ?? false }
        chat.onAnswer = { [weak self] question, answer, visual in
            self?.appendTurn(question: question, answer: answer, visual: visual)
        }
        onSuspendConversation = { [weak chat] in
            if chat?.isOpen == true { chat?.close() } else { chat?.suspendVoice() }
        }
        onEndConversation = { [weak chat] in chat?.close() }
    }
}
