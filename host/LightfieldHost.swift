// Standalone lightweight macOS native host for Lightfield (staged HTML+SVG canvas)
// and native Markdown cards, floating notes, inline-Markdown toasts, and screen annotations.
// Only explicit voice actions request microphone and on-device Speech access.
//
// Build with:
//   swiftc -O -framework AppKit -framework QuartzCore -framework WebKit \
//     LightfieldHost.swift PanelCore.swift MarkdownRenderer.swift \
//     OverlayCanvas.swift NotesWindow.swift Captions.swift Lightfield.swift \
//     -o lightfield-host
import AppKit
import Darwin
import Foundation
import QuartzCore
import WebKit

final class LightfieldHostApp: NSObject, NSApplicationDelegate {
    let socketPath: String
    let idleTimeoutSeconds: TimeInterval
    let anchor: Panel
    let overlay = AnnotationOverlay()
    let notes = FloatingNotesWindow()
    let lightfield = Lightfield()
    lazy var captions = Captions(anchor: anchor)
    private var serverFD: Int32 = -1
    private var acceptQueue = DispatchQueue(label: "com.lightfield.host.accept", qos: .userInteractive)
    private var forwardReplyOnly = false
    private let canvasChat = CardConversation()
    private let markdownChat = CardConversation()
    private let talkChip = Panel("Lightfield · 语音", size: NSSize(width: 118, height: 28))
    private var markdownText = ""
    private var markdownFrame = NSRect.zero
    private var presentation = 0

    private func setupConversation() {
        let button = NSButton(title: "语音对话", target: self, action: #selector(talkToMarkdown))
        button.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.toolTip = "点击后开始听写，停顿自动发送到 SuperA"
        button.bezelStyle = .rounded
        button.frame = talkChip.contentView!.bounds
        talkChip.contentView?.addSubview(button)
        talkChip.level = .popUpMenu
        overlay.onStateChange = { [weak self] in
            self?.markdownText = ""
            self?.talkChip.orderOut(nil)
            self?.markdownChat.close()
        }
        lightfield.onEndConversation = { [weak self] in self?.canvasChat.close() }
        markdownChat.onFinish = { [weak self] in
            guard let self, self.overlay.isVisible, !self.markdownText.isEmpty else { return }
            self.talkChip.orderFrontRegardless()
        }
    }

    private func openCanvasChat(voice: Bool) {
        guard lightfield.active, !lightfield.minimized else { return }
        markdownChat.close()
        lightfield.holdForConversation()
        canvasChat.open(parent: lightfield.window, anchor: lightfield.window.frame,
                        text: lightfield.currentCardText, startVoice: voice)
    }

    @objc private func talkToMarkdown() {
        guard overlay.isVisible, !markdownText.isEmpty else { return }
        canvasChat.close()
        talkChip.orderOut(nil)
        overlay.holdForConversation()
        markdownChat.open(parent: overlay.window, anchor: markdownFrame, text: markdownText, startVoice: true)
    }

    private func attachTalkChip(_ obj: [String: Any], text: String) {
        guard let id = overlay.items.last?["id"] as? String, let frame = overlay.itemHitRects[id] else { return }
        markdownChat.bind(obj["superaSource"] as? [String: Any])
        markdownText = text
        markdownFrame = overlay.window.convertToScreen(frame)
        let area = overlay.window.screen?.visibleFrame ?? overlay.window.frame
        talkChip.setFrameOrigin(NSPoint(x: max(area.minX, min(markdownFrame.minX, area.maxX - 118)),
                                       y: min(area.maxY - 28, max(area.minY, markdownFrame.maxY + 2))))
        talkChip.orderFrontRegardless()
    }

    private var lastActivityAt: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var idleTimer: Timer?
    private var theme = PanelTheme()

    init(socketPath: String, idleTimeoutSeconds: TimeInterval) {
        self.socketPath = socketPath
        self.idleTimeoutSeconds = idleTimeoutSeconds
        let screenFrame = activeDisplayScreen()?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        self.anchor = Panel("Lightfield · Anchor", size: NSSize(width: 80, height: 24))
        self.anchor.setFrameOrigin(NSPoint(x: round(screenFrame.midX - 40), y: screenFrame.maxY - 34))
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        NSApp.setActivationPolicy(.accessory)
        captions.anchorMode = "top_right"
        notes.applyTheme(theme)
        lightfield.onReply = { [weak self] mode, question, quote, cardText in
            self?.handleLightfieldReply(mode: mode, question: question, quote: quote, cardText: cardText)
        }
        setupConversation()
        startUnixSocketServer()
        if idleTimeoutSeconds > 0 {
            idleTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
                self?.checkIdleExit()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        canvasChat.close()
        markdownChat.close()
        cleanupSocket()
    }

    private func handleLightfieldReply(mode: String, question: String, quote: String, cardText: String) {
        if canvasChat.isOpen {
            canvasChat.enqueue(question, quote: quote)
            return
        }
        let entry: [String: Any] = [
            "ts": Int(Date().timeIntervalSince1970),
            "mode": mode,
            "question": question,
            "quote": quote,
            "cardText": String(cardText.prefix(2000)),
        ]
        // A legacy SkyDive canvas never persisted the user’s selected text here.
        if !forwardReplyOnly {
            let logDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".local/state/lightfield")
            try? FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
            let logFile = logDir.appendingPathComponent("replies.jsonl")
            if var line = try? JSONSerialization.data(withJSONObject: entry) {
                line.append(UInt8(ascii: "\n"))
                if FileManager.default.fileExists(atPath: logFile.path),
                   let fh = try? FileHandle(forWritingTo: logFile) {
                    fh.seekToEndOfFile()
                    fh.write(line)
                    try? fh.close()
                } else {
                    try? line.write(to: logFile)
                    Darwin.chmod(logFile.path, 0o600)
                }
            }
        }
        // Forward to live SkyDive control.sock if running so voice/agent answers directly.
        let skySock = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/state/skydive/control.sock").path
        var payload = entry
        payload["op"] = "lightfield_reply"
        if forwardUnixSocket(path: skySock, payload: payload) {
            captions.show(mode == "sideask" ? "已发送划词追问给 SkyDive…" : "已发送追问给 SkyDive…", save: false)
        } else if forwardReplyOnly {
            captions.show("SkyDive 未连接，追问未发送。", save: false)
        } else {
            openCanvasChat(voice: false)
            canvasChat.enqueue(question, quote: quote)
        }
    }

    private func forwardUnixSocket(path: String, payload: [String: Any]) -> Bool {
        guard FileManager.default.fileExists(atPath: path),
              var data = try? JSONSerialization.data(withJSONObject: payload) else { return false }
        data.append(UInt8(ascii: "\n"))
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < maxLen else { return false }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: UInt8.self, capacity: maxLen) { dst in
                for i in 0..<bytes.count { dst[i] = bytes[i] }
                dst[bytes.count] = 0
            }
        }
        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard res == 0 else { return false }
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            _ = Darwin.write(fd, base, data.count)
        }
        return true
    }

    private func cleanupSocket() {
        if serverFD >= 0 {
            Darwin.close(serverFD)
            serverFD = -1
        }
        try? FileManager.default.removeItem(atPath: socketPath)
    }

    private func checkIdleExit() {
        let anyVisible = overlay.isVisible || notes.isOpen || captions.isVisible || lightfield.active || lightfield.preparing
        if anyVisible {
            lastActivityAt = ProcessInfo.processInfo.systemUptime
            return
        }
        if ProcessInfo.processInfo.systemUptime - lastActivityAt >= idleTimeoutSeconds {
            cleanupSocket()
            NSApp.terminate(nil)
        }
    }

    private func startUnixSocketServer() {
        let dir = (socketPath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(atPath: socketPath)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            fputs("lightfield-host: socket() failed\n", stderr)
            NSApp.terminate(nil)
            return
        }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketPath.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < maxLen else {
            fputs("lightfield-host: socket path too long\n", stderr)
            Darwin.close(fd)
            NSApp.terminate(nil)
            return
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: UInt8.self, capacity: maxLen) { dst in
                for i in 0..<bytes.count { dst[i] = bytes[i] }
                dst[bytes.count] = 0
            }
        }
        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindRes == 0 else {
            fputs("lightfield-host: bind() failed errno=\(errno)\n", stderr)
            Darwin.close(fd)
            NSApp.terminate(nil)
            return
        }
        Darwin.chmod(socketPath, 0o600)
        guard Darwin.listen(fd, 16) == 0 else {
            fputs("lightfield-host: listen() failed errno=\(errno)\n", stderr)
            Darwin.close(fd)
            NSApp.terminate(nil)
            return
        }
        serverFD = fd

        acceptQueue.async { [weak self] in
            self?.acceptLoop(listenFD: fd)
        }
    }

    private func acceptLoop(listenFD: Int32) {
        while true {
            var clientAddr = sockaddr()
            var clientLen = socklen_t(MemoryLayout<sockaddr>.size)
            let clientFD = Darwin.accept(listenFD, &clientAddr, &clientLen)
            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }
            handleClient(clientFD)
        }
    }

    private func handleClient(_ clientFD: Int32) {
        defer { Darwin.close(clientFD) }
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 8192)
        while data.count < 512 * 1024 {
            let n = Darwin.read(clientFD, &buf, buf.count)
            if n <= 0 { break }
            data.append(buf, count: n)
            if data.contains(UInt8(ascii: "\n")) { break }
        }
        guard let line = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !line.isEmpty,
              let jsonData = line.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any] else {
            writeReply(clientFD, ["ok": false, "error": "invalid_json"])
            return
        }
        var reply: [String: Any] = ["ok": true]
        var shouldQuit = false
        DispatchQueue.main.sync {
            let res = self.dispatchCommand(obj)
            reply = res.0
            shouldQuit = res.1
        }
        writeReply(clientFD, reply)
        if shouldQuit {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.cleanupSocket()
                NSApp.terminate(nil)
            }
        }
    }

    private func writeReply(_ fd: Int32, _ obj: [String: Any]) {
        guard var encoded = try? JSONSerialization.data(withJSONObject: obj) else { return }
        encoded.append(UInt8(ascii: "\n"))
        encoded.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < encoded.count {
                let n = Darwin.write(fd, base.advanced(by: sent), encoded.count - sent)
                if n <= 0 { break }
                sent += n
            }
        }
    }

    private func dispatchCommand(_ obj: [String: Any]) -> ([String: Any], Bool) {
        lastActivityAt = ProcessInfo.processInfo.systemUptime
        let op = (obj["op"] as? String ?? "").lowercased()
        switch op {
        case "ping", "status":
            return ([
                "ok": true,
                "mode": "standalone",
                "pid": Int(ProcessInfo.processInfo.processIdentifier),
                "lightfieldActive": lightfield.active,
                "conversationOpen": canvasChat.isOpen || markdownChat.isOpen,
                "voiceActive": canvasChat.listening || markdownChat.listening,
                "cardTalkAvailable": talkChip.isVisible,
                "canvasTalkAvailable": lightfield.active && !lightfield.voiceButton.isHidden,
                "lightfieldPreparing": lightfield.preparing,
                "lightfieldPhases": lightfield.lastPhases,
                "lightfieldCountdown": lightfield.countdownText,
                "cardCountdown": overlay.countdownText,
                "overlayVisible": overlay.isVisible,
                "notesOpen": notes.isOpen,
                "notesPreview": notes.previewMode,
                "toastVisible": captions.isVisible,
            ], false)

        case "lightfield_prepare":
            guard let w = (obj["width"] as? NSNumber)?.intValue,
                  let h = (obj["height"] as? NSNumber)?.intValue,
                  (240...1080).contains(w), (100...650).contains(h) else {
                return (["ok": false, "error": "invalid_dimensions"], false)
            }
            presentation += 1
            lightfield.slowPreview = (obj["slow"] as? Bool) ?? false
            lightfield.prepare(width: w, height: h)
            return (["ok": true, "op": "lightfield_prepare", "width": w, "height": h, "mode": "standalone"], false)

        case "lightfield":
            presentation += 1
            let version = presentation
            forwardReplyOnly = obj["forwardReplyOnly"] as? Bool ?? false
            canvasChat.bind(obj["superaSource"] as? [String: Any])
            if forwardReplyOnly { lightfield.onVoice = nil }
            else { lightfield.onVoice = { [weak self] in self?.openCanvasChat(voice: true) } }
            let duration = max(0, min(300, (obj["duration"] as? NSNumber)?.intValue ?? 18))
            let slow = (obj["slow"] as? Bool) ?? false
            var data: [String: Any] = [
                "html": (obj["html"] as? String) ?? "",
                "plain": (obj["plain"] as? String) ?? "",
                "width": (obj["width"] as? NSNumber)?.intValue ?? 720,
                "height": (obj["height"] as? NSNumber)?.intValue ?? 340,
                "requestMs": (obj["requestMs"] as? NSNumber)?.intValue ?? 0,
                "validationMs": (obj["validationMs"] as? NSNumber)?.doubleValue ?? 0.0,
            ]
            if let lf = obj["lightfield"] as? [String: Any] {
                for (k, v) in lf { data[k] = v }
            }
            let plain = (data["plain"] as? String) ?? ""
            let fallback: () -> Void = { [weak self] in
                guard let self, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                self.captions.show(plain, save: true, user: nil)
            }
            lightfield.slowPreview = slow
            if slow,
               let w = data["width"] as? Int,
               let h = data["height"] as? Int,
               (240...1080).contains(w), (100...650).contains(h),
               let html = data["html"] as? String, !html.isEmpty {
                // Staged slow showcase: 0.1s outline -> 1.1s plain text -> 2.3s full WebKit HTML+SVG
                lightfield.prepare(width: w, height: h)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.10) { [weak self] in
                    guard self?.presentation == version, self?.lightfield.preparing == true else { return }
                    self?.lightfield.previewText(plain)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.30) { [weak self] in
                    guard self?.presentation == version, self?.lightfield.preparing == true else { return }
                    _ = self?.lightfield.show(data, duration: duration, fallback: fallback)
                }
                return (["ok": true, "op": "lightfield", "slow": true, "mode": "standalone"], false)
            }
            let accepted = lightfield.show(data, duration: duration, fallback: fallback)
            if !accepted {
                return (["ok": false, "error": "lightfield_rejected"], false)
            }
            return (["ok": true, "op": "lightfield", "slow": false, "mode": "standalone"], false)

        case "lightfield_dismiss":
            lightfield.dismiss()
            return (["ok": true, "op": "lightfield_dismiss", "mode": "standalone"], false)

        case "card":
            let text = (obj["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return (["ok": false, "error": "empty_text"], false) }
            var item: [String: Any] = [
                "type": "callout",
                "text": text,
                "position": (obj["position"] as? String) ?? "top_right",
                "color": (obj["color"] as? String) ?? "cyan",
                "fontSize": (obj["fontSize"] as? NSNumber)?.doubleValue ?? 14.0,
            ]
            if let title = obj["title"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                item["title"] = title.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let xy = obj["xy"] { item["xy"] = xy }
            let payload: [String: Any] = [
                "action": "draw",
                "items": [item],
                "sticky": (obj["sticky"] as? Bool) ?? false,
                "duration": (obj["duration"] as? NSNumber)?.intValue ?? 18,
                "replace": (obj["replace"] as? Bool) ?? true,
                "animate": (obj["animate"] as? Bool) ?? true,
            ]
            overlay.handle(payload, captions: captions)
            attachTalkChip(obj, text: text)
            return (["ok": true, "op": "card", "mode": "standalone"], false)

        case "draw":
            guard let items = obj["items"] as? [[String: Any]], !items.isEmpty else {
                return (["ok": false, "error": "empty_items"], false)
            }
            var payload: [String: Any] = [
                "action": "draw",
                "items": items,
                "sticky": (obj["sticky"] as? Bool) ?? false,
                "duration": (obj["duration"] as? NSNumber)?.intValue ?? 18,
                "replace": (obj["replace"] as? Bool) ?? true,
                "animate": (obj["animate"] as? Bool) ?? true,
            ]
            if let style = obj["style"] as? [String: Any] { payload["style"] = style }
            overlay.handle(payload, captions: captions)
            return (["ok": true, "op": "draw", "count": items.count, "mode": "standalone"], false)

        case "clear":
            let animated = (obj["animated"] as? Bool) ?? true
            overlay.clear(animated: animated)
            lightfield.dismiss()
            if (obj["all"] as? Bool) == true {
                captions.dismiss(forget: true)
                notes.close()
            }
            return (["ok": true, "op": "clear", "mode": "standalone"], false)

        case "note":
            var payload: [String: Any] = [
                "action": (obj["action"] as? String) ?? "open",
            ]
            if let text = obj["text"] as? String { payload["text"] = text }
            if let content = obj["content"] as? String { payload["content"] = content }
            if let pin = obj["keepOnTop"] as? Bool { payload["keepOnTop"] = pin }
            if let prev = obj["preview"] as? Bool { payload["preview"] = prev }
            if let app = obj["append"] as? Bool { payload["append"] = app }
            notes.handle(payload)
            return ([
                "ok": true,
                "op": "note",
                "notesOpen": notes.isOpen,
                "preview": notes.previewMode,
                "mode": "standalone",
            ], false)

        case "toast":
            let text = (obj["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return (["ok": false, "error": "empty_text"], false) }
            if let dur = (obj["duration"] as? NSNumber)?.intValue {
                captions.duration = max(0, dur)
            }
            if let fs = (obj["fontSize"] as? NSNumber)?.doubleValue {
                captions.fontSize = CGFloat(fs)
            }
            if let anc = obj["anchor"] as? String, !anc.isEmpty {
                captions.anchorMode = anc
            }
            captions.show(text, save: true, user: obj["user"] as? String)
            return (["ok": true, "op": "toast", "mode": "standalone"], false)

        case "theme":
            if let style = obj["style"] as? [String: Any] {
                theme = PanelTheme.from(
                    style: style,
                    fallbackBg: PanelPalette.drawerBg,
                    fallbackText: .white,
                    fallbackAccent: PanelPalette.blue
                )
                notes.applyTheme(theme)
                captions.applyTheme(style, replay: captions.isVisible)
            }
            return (["ok": true, "op": "theme", "mode": "standalone"], false)

        case "quit":
            overlay.clear(animated: false)
            lightfield.dismiss()
            captions.dismiss(forget: true)
            notes.close()
            return (["ok": true, "op": "quit", "mode": "standalone"], true)

        default:
            return (["ok": false, "error": "unknown_op:\(op)"], false)
        }
    }
}

var socketPath = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".local/state/lightfield/overlay.sock").path
var idleTimeout: TimeInterval = 300.0
var argIdx = 1
while argIdx < CommandLine.arguments.count {
    let arg = CommandLine.arguments[argIdx]
    if arg == "--socket", argIdx + 1 < CommandLine.arguments.count {
        socketPath = CommandLine.arguments[argIdx + 1]
        argIdx += 2
    } else if arg == "--idle-timeout", argIdx + 1 < CommandLine.arguments.count {
        idleTimeout = TimeInterval(CommandLine.arguments[argIdx + 1]) ?? 300.0
        argIdx += 2
    } else {
        argIdx += 1
    }
}

let app = NSApplication.shared
let delegate = LightfieldHostApp(socketPath: socketPath, idleTimeoutSeconds: idleTimeout)
app.delegate = delegate
app.run()
