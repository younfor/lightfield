import AppKit
import WebKit

/// Navigation belongs to the issuer. The reply bridge may later bind a
/// different session. Never let rendered HTML or a reply change this link.
struct CardOrigin {
    let url: URL
    let name: String
    var hint: String { "回到原会话 · " + name }

    init?(source: [String: Any], link: String?) {
        if let link, !link.isEmpty {
            guard link.utf8.count <= 2048, !link.contains("\\"),
                  link.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
                  let url = URL(string: link), let host = url.host, !host.isEmpty,
                  url.user == nil, url.password == nil else { return nil }
            if url.scheme == "codex", host == "threads",
               let id = UUID(uuidString: String(url.path.dropFirst())),
               link.lowercased() == "codex://threads/" + id.uuidString.lowercased() {
                name = "Codex"
            } else if url.scheme == "https", link.hasPrefix("https://") {
                name = host
            } else { return nil }
            self.url = url
            return
        }
        guard let id = source["id"] as? String, id.utf8.count <= 128,
              id.range(of: "^t[0-9a-z]+$", options: .regularExpression) != nil,
              let created = source["createdAt"] as? Int, created > 0,
              let port = (source["port"] ?? 43180) as? Int, (1...65535).contains(port) else { return nil }
        var target = URLComponents()
        target.scheme = "http"
        target.host = "127.0.0.1"
        target.port = port
        target.path = "/"
        var fragment = URLComponents()
        fragment.queryItems = [URLQueryItem(name: "session", value: id),
                               URLQueryItem(name: "createdAt", value: String(created))]
        target.percentEncodedFragment = fragment.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = target.url else { return nil }
        self.url = url
        name = "SuperA"
    }
}

class LightfieldSurface: NSView {
    override func makeBackingLayer() -> CALayer {
        let layer = CAGradientLayer()
        layer.startPoint = CGPoint(x: 0, y: 0.5)
        layer.endPoint = CGPoint(x: 1, y: 0.5)
        return layer
    }
}

private final class LightfieldReplyField: NSTextField {
    var onClick: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        onClick?()
        super.mouseDown(with: event)
    }
}

/// Native draggable header bar above the Lightfield canvas.
/// Allows effortless normal dragging (no modifier key), double-click to minimize/restore,
/// and houses all action buttons completely outside the HTML canvas so content is never obscured.
final class LightfieldDragBar: LightfieldSurface {
    var onDoubleClick: (() -> Void)?

    // The grip and caption are part of the drag target, including on the first click.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton ? hit : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        window?.performDrag(with: event)
    }
}

/// WKWebView subclass for Lightfield that enables single-click text selection,
/// Option-drag window movement, Cmd+C / Cmd+A / Cmd+K (SideAsk) / Cmd+M (Minimize)
/// in accessory apps without an Edit menu, and Esc to dismiss.
final class LightfieldWebView: WKWebView {
    var onCopy: (() -> Void)?
    var onSelectAll: (() -> Void)?
    var onSideAsk: (() -> Void)?
    var onMinimize: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onSuggestion: ((String, String) -> Void)?
    private var press: NSPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.option) {
            window?.performDrag(with: event)
            return
        }
        press = event.clickCount == 1 ? event.locationInWindow : nil
        window?.makeKey()
        super.mouseDown(with: event)
    }

    // Only a native, stationary click can prepare a draft. No page-to-host
    // message handler, navigation URL, payload attribute or send action.
    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        defer { press = nil }
        guard let press, onSuggestion != nil, event.clickCount == 1,
              hypot(press.x - event.locationInWindow.x, press.y - event.locationInWindow.y) < 3 else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let js = """
        const chip = document.elementFromPoint(x,y)?.closest('span[data-lf-ask]');
        if (!chip || chip.childElementCount || !getSelection().isCollapsed) return '';
        const topic = globalThis.__lfTopics?.get(chip);
        return [chip.innerText.trim(), topic?.innerText.trim() || ''];
        """
        callAsyncJavaScript(js, arguments: ["x":pt.x/pageZoom, "y":(isFlipped ? pt.y : bounds.height-pt.y)/pageZoom],
                            in: nil, in: .defaultClient) { [weak self] result in
            guard case .success(let value) = result, let pair = value as? [String], pair.count == 2,
                  !pair[0].isEmpty, pair[0].count <= 80,
                  pair[0].rangeOfCharacter(from: .controlCharacters) == nil else { return }
            self?.onSuggestion?(pair[0], pair[1])
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Leave editing shortcuts, candidate confirmation and Esc to AppKit.
        if window?.firstResponder is NSTextView { return false }
        if event.keyCode == 53 {
            onDismiss?()
            return true
        }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == .command {
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if key == "c" {
                onCopy?()
                return true
            }
            if key == "a" {
                onSelectAll?()
                return true
            }
            if key == "k" {
                onSideAsk?()
                return true
            }
            if key == "m" {
                onMinimize?()
                return true
            }
            if key == "w" {
                onDismiss?()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onDismiss?()
    }
}

/// One static, selectable desktop answer with a dedicated draggable header bar
/// (SideAsk/Reply, Copy, Minimize & Close) placed outside the HTML canvas so controls never cover content.
/// Capturable in screenshots (`sharingType = .readOnly`) by default.
/// The timing strip, reply bar, and top bar are native UI. Markup cannot write timing values or call Swift.
final class Lightfield: NSObject, WKNavigationDelegate, NSTextFieldDelegate {
    private static let topBarHeight: CGFloat = 32
    private static let loadingColor = NSColor(srgbRed: 0.065, green: 0.116, blue: 0.16, alpha: 1)
    private var edgeColors: [NSColor] = []
    private var buttonInk = NSColor.white
    private static let statusHeight: CGFloat = 28
    private static let composerHeight: CGFloat = 38
    private static let bottomAreaHeight: CGFloat = statusHeight + composerHeight + 10
    let footer = LightfieldSurface()
    private let separator = CALayer()
    private let timerLabel = NSTextField(labelWithString: "")
    private var bottomColors: [NSColor] = []
    private var pendingStatus: String?
    private var turnStatus: String?
    private var heldForConversation = false
    private static let minimizedWidth: CGFloat = 272
    private static let minimizedHeight: CGFloat = 36

    let window = Panel("SkyDive · Lightfield", size: NSSize(width: 640, height: 340), sharingType: .readOnly, nonactivating: false)
    let topBar = LightfieldDragBar()
    private let dragGrip = NSView()
    private let barTitle = NSTextField(labelWithString: "Lightfield")
    let closeButton = NSButton()
    let minimizeButton = NSButton()
    let copyButton = NSButton()
    let replyButton = NSButton()
    let voiceButton = NSButton()
    let phaseButton = NSButton()
    let originButton = NSButton()
    private var issuer: CardOrigin?
    var openOrigin: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    private var voiceStatus: String?

    @objc private func jumpToOrigin() {
        guard let issuer else { return }
        if openOrigin(issuer.url) { minimize() }
        else { setTurnStatus("无法打开原会话 · " + issuer.name) }
    }

    func showVoice(_ active: Bool, _ partial: String) {
        let changed = active != (voiceStatus != nil)
        voiceStatus = active ? (partial.isEmpty ? "正在听 · 停顿自动发送 · 点麦克风关闭后续语音" : "正在听 · " + partial) : nil
        guard changed else { layoutFooter(); return }
        voiceButton.toolTip = active ? "停止听写并关闭后续卡片语音" : "开启连续听写 · 停顿自动发送，后续卡片也开启"
        voiceButton.setAccessibilityLabel(voiceButton.toolTip)
        voiceButton.layer?.backgroundColor = active ? NSColor.systemMint.withAlphaComponent(0.22).cgColor : nil
        setButtonSymbol(voiceButton, name: active ? "mic.fill" : "mic", tint: active ? .systemMint : buttonInk)
        layoutFooter()
    }
    private let phasePopover = NSPopover()
    private var sourceName = ""
    private var sourceID = ""
    var onVoice: (() -> Void)? {
        didSet {
            // A stream may have laid out the bar before its route was known.
            if let page = web, !minimized { layoutTopBar(in: page.frame, compact: false) }
        }
    }
    var onEndConversation: (() -> Void)?
    var onSuspendConversation: (() -> Void)?
    func holdForConversation() {
        heldForConversation = true
        countdown.cancel()
        layoutFooter()
    }
    @objc private func voiceClicked() {
        guard presented else { return }
        holdForConversation()
        onVoice?()
    }

    private let replyBar = NSView()
    let visualButton = NSButton()
    private(set) var visualTurns = true
    @objc private func toggleVisualTurns() {
        visualTurns.toggle()
        holdForConversation()
    }
    private let quoteChip = NSView()
    private let quoteLabel = NSTextField(labelWithString: "")
    private let quoteClearButton = NSButton()
    private let replyInput = LightfieldReplyField()
    private let replySendButton = NSButton()
    private var web: LightfieldWebView?
    private var designSize = NSSize.zero
    private var baseCanvasFrame = NSRect.zero
    private var extraBottomHeight: CGFloat = 0
    // The field is always visible on a rendered card. Only a deliberate edit
    // claims keyboard focus or cancels a caller-specified countdown.
    private var replyActive = false
    private var replySession = 0
    var editingReply: Bool { replyActive && replyInput.currentEditor() != nil }
    private var activeQuote = ""
    private(set) var minimized = false
    private var expandedFrame = NSRect.zero
    private let countdown = DismissCountdown()
    var countdownText: String { countdown.visibleText }
    private var scaffold: NSView?
    private var headline: NSTextField?
    private var lines: [CALayer] = []
    private var plain = ""
    private var fullPlain = ""
    private var suggestedDraft = ""
    private var renderedText = ""
    private(set) var preparing = false
    private var started = 0.0
    private var generation = 0
    private var duration = 0
    private var presented = false
    private var failure: (() -> Void)?
    private let timing = NSTextField(labelWithString: "")
    private var phases: [String] = []
    private(set) var lastPhases: [String] = []
    var onPresented: (() -> Void)?
    var onDisplay: (([String]) -> Void)?
    var onReply: ((_ mode: String, _ question: String, _ quote: String, _ cardText: String) -> Void)?
    var onStateChange: ((_ active: Bool, _ cardText: String) -> Void)?
    var active: Bool { web != nil }
    var currentCardText: String {
        let t = renderedText.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? fullPlain : t
    }
    private var now: Double { ProcessInfo.processInfo.systemUptime * 1000 }

    var slowPreview = false

    func previewText(_ text: String) {
        plain = text
        fullPlain = text
        showText()
        updateStrip("离线试映 · 正文")
    }

    override init() {
        super.init()
        window.ignoresMouseEvents = false
        // Keep the canvas passive on presentation, focus it on user interaction.
        window.becomesKeyOnlyIfNeeded = false
        window.hasShadow = false
        window.sharingType = .readOnly
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        footer.wantsLayer = true
        footer.layer?.cornerRadius = 14
        footer.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        footer.layer?.addSublayer(separator)
        for field in [timing, timerLabel] {
            field.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            field.maximumNumberOfLines = 1
            field.lineBreakMode = .byTruncatingTail
            footer.addSubview(field)
        }
        timerLabel.alignment = .right
        countdown.inlineLabel = timerLabel
        footer.addSubview(replyBar)
        setupTopBar()
        setupReplyBar()
    }

    private func setupTopBar() {
        topBar.wantsLayer = true
        topBar.toolTip = "拖动移动 · 双击最小化 · 选中文字后 ⌘C 复制"
        topBar.onDoubleClick = { [weak self] in self?.toggleMinimize() }

        dragGrip.wantsLayer = true
        dragGrip.layer?.cornerRadius = 2
        topBar.addSubview(dragGrip)

        barTitle.font = .systemFont(ofSize: 11.5, weight: .medium)
        barTitle.lineBreakMode = .byTruncatingTail
        barTitle.isSelectable = false
        topBar.addSubview(barTitle)

        configureActionButton(closeButton, symbolName: "xmark", tooltip: "关闭 (Esc)", action: #selector(closeClicked))
        configureActionButton(minimizeButton, symbolName: "minus", tooltip: "最小化 / 展开 (⌘M，双击标题栏)", action: #selector(minimizeClicked))
        configureActionButton(copyButton, symbolName: "doc.on.doc", tooltip: "复制文字 (可选中后 ⌘C)", action: #selector(copyClicked))
        configureActionButton(replyButton, symbolName: "bubble.left.and.text.bubble.right", tooltip: "追问 / SideAsk (选字划词追问，⌘K)", action: #selector(replyToggleClicked))

        configureActionButton(voiceButton, symbolName: "mic", tooltip: "开启连续听写 · 停顿自动发送，后续卡片也开启", action: #selector(voiceClicked))
        configureActionButton(phaseButton, symbolName: "clock", tooltip: "渲染明细", action: #selector(togglePhases))
        phasePopover.behavior = .transient
        configureActionButton(originButton, symbolName: "arrow.up.forward.square", tooltip: "回到原会话", action: #selector(jumpToOrigin))
        topBar.addSubview(originButton)
        topBar.addSubview(phaseButton)
        topBar.addSubview(voiceButton)
        topBar.addSubview(replyButton)
        topBar.addSubview(copyButton)
        topBar.addSubview(minimizeButton)
        topBar.addSubview(closeButton)
    }

    private func configureActionButton(_ button: NSButton, symbolName: String, tooltip: String, action: Selector) {
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.title = ""
        button.toolTip = tooltip
        button.target = self
        button.action = action
        button.wantsLayer = true
        button.layer?.cornerRadius = 6
        button.showsBorderOnlyWhileMouseInside = true
        setButtonSymbol(button, name: symbolName, tint: buttonInk)
    }

    private func setButtonSymbol(_ button: NSButton, name: String, tint: NSColor) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        if let img = NSImage(systemSymbolName: name, accessibilityDescription: button.toolTip)?
            .withSymbolConfiguration(cfg) {
            img.isTemplate = true
            button.image = img
            button.contentTintColor = tint
        } else {
            switch name {
            case "xmark": button.title = "×"
            case "minus": button.title = "−"
            case "arrow.up.left.and.arrow.down.right": button.title = "↗"
            case "doc.on.doc": button.title = "复制"
            default: button.title = "问"
            }
        }
    }

    private func setupReplyBar() {
        replyBar.isHidden = true
        replyBar.wantsLayer = true
        replyBar.layer?.cornerRadius = 11
        replyBar.layer?.borderWidth = 1
        replyInput.onClick = { [weak self] in
            guard let self, !self.replyActive else { return }
            self.openReplyBar(quote: "")
        }
        replyInput.setAccessibilityLabel("追问这张卡片")

        quoteChip.wantsLayer = true
        quoteChip.layer?.backgroundColor = NSColor(calibratedRed: 0.11, green: 0.34, blue: 0.40, alpha: 0.88).cgColor
        quoteChip.layer?.cornerRadius = 8
        quoteChip.isHidden = true

        quoteLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        quoteLabel.textColor = NSColor(calibratedRed: 0.82, green: 0.97, blue: 0.94, alpha: 1)
        quoteLabel.lineBreakMode = .byTruncatingTail
        quoteChip.addSubview(quoteLabel)

        quoteClearButton.isBordered = false
        quoteClearButton.title = "×"
        quoteClearButton.font = .systemFont(ofSize: 12, weight: .bold)
        quoteClearButton.contentTintColor = NSColor(white: 0.88, alpha: 0.9)
        quoteClearButton.toolTip = "取消划词引用，改为回复整张卡片"
        quoteClearButton.target = self
        quoteClearButton.action = #selector(clearQuoteClicked)
        quoteChip.addSubview(quoteClearButton)

        replyInput.isBordered = false
        replyInput.drawsBackground = false
        replyInput.focusRingType = .none
        replyInput.font = .systemFont(ofSize: 13.5, weight: .regular)
        replyInput.textColor = .white
        replyInput.delegate = self
        replyInput.target = self
        replyInput.action = #selector(submitReplyClicked)

        replySendButton.isBordered = false
        replySendButton.title = ""
        replySendButton.toolTip = "发送追问 (Enter)"
        replySendButton.target = self
        replySendButton.action = #selector(submitReplyClicked)
        let sendCfg = NSImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
        if let img = NSImage(systemSymbolName: "arrow.up.circle.fill", accessibilityDescription: "发送")?
            .withSymbolConfiguration(sendCfg) {
            img.isTemplate = true
            replySendButton.image = img
            replySendButton.contentTintColor = NSColor(calibratedRed: 0.56, green: 0.90, blue: 0.83, alpha: 1)
        } else {
            replySendButton.title = "发送"
        }

        visualButton.isBordered = false
        visualButton.wantsLayer = true
        visualButton.layer?.cornerRadius = 8
        visualButton.target = self
        visualButton.action = #selector(toggleVisualTurns)
        visualButton.setAccessibilityLabel("连续图文")
        replyBar.addSubview(visualButton)
        replyBar.addSubview(quoteChip)
        replyBar.addSubview(replyInput)
        replyBar.addSubview(replySendButton)
    }

    @objc private func closeClicked() {
        dismiss()
    }

    @objc private func minimizeClicked() {
        toggleMinimize()
    }

    @objc private func copyClicked() {
        copyText()
    }

    @objc private func replyToggleClicked() {
        if minimized {
            restore()
        }
        if replyActive {
            closeReplyBar()
        } else {
            openReplyBarCapturingSelection()
        }
    }

    @objc private func clearQuoteClicked() {
        activeQuote = ""
        layoutFooter()
    }

    @objc private func submitReplyClicked() {
        guard replyActive else { return }
        let q = replyInput.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        suggestedDraft = ""
        let quote = activeQuote.trimmingCharacters(in: .whitespacesAndNewlines)
        let mode = quote.isEmpty ? "reply" : "sideask"
        let cardText = currentCardText
        replyInput.stringValue = ""
        activeQuote = ""
        closeReplyBar()
        setTurnStatus("正在发送…")
        onReply?(mode, q, quote, cardText)
    }

    func toggleMinimize() {
        if minimized {
            restore()
        } else {
            minimize()
        }
    }

    func minimize() {
        guard !minimized, active || preparing, let root = window.contentView else { return }
        countdown.cancel()
        if replyActive { closeReplyBar() }
        onSuspendConversation?()
        phasePopover.close()
        expandedFrame = window.frame
        minimized = true
        web?.isHidden = true
        scaffold?.isHidden = true
        footer.isHidden = true
        replyBar.isHidden = true

        let pillW = Self.minimizedWidth
        let pillH = Self.minimizedHeight
        let area = (activeDisplayScreen(preferring: NSPoint(x: expandedFrame.midX, y: expandedFrame.midY))
            ?? NSScreen.screens.first)?.visibleFrame ?? expandedFrame
        let targetX = min(max(area.minX + 8, expandedFrame.maxX - pillW), area.maxX - pillW - 8)
        let targetY = min(max(area.minY + 8, expandedFrame.maxY - pillH), area.maxY - pillH - 8)
        let pillFrame = NSRect(x: targetX, y: targetY, width: pillW, height: pillH)
        window.setFrame(pillFrame, display: true)
        root.frame = NSRect(origin: .zero, size: pillFrame.size)
        layoutTopBar(in: NSRect(origin: .zero, size: pillFrame.size), compact: true)
    }

    func restore() {
        guard minimized, let root = window.contentView else { return }
        minimized = false
        let pillFrame = window.frame
        var targetSize = expandedFrame.size
        if targetSize.width < 240 || targetSize.height < 140 {
            targetSize = NSSize(
                width: baseCanvasFrame.width,
                height: baseCanvasFrame.height + Self.bottomAreaHeight + Self.topBarHeight
            )
        }
        let area = (activeDisplayScreen(preferring: NSPoint(x: pillFrame.midX, y: pillFrame.midY))
            ?? NSScreen.screens.first)?.visibleFrame ?? pillFrame
        let x = min(max(area.minX + 8, pillFrame.maxX - targetSize.width), area.maxX - targetSize.width - 8)
        let y = min(max(area.minY + 8, pillFrame.maxY - targetSize.height), area.maxY - targetSize.height - 8)
        let restored = NSRect(x: x, y: y, width: targetSize.width, height: targetSize.height)
        window.setFrame(restored, display: true)
        root.frame = NSRect(origin: .zero, size: restored.size)

        let canvasY = Self.bottomAreaHeight + extraBottomHeight
        let pageFrame = NSRect(x: baseCanvasFrame.minX, y: canvasY, width: baseCanvasFrame.width, height: baseCanvasFrame.height)
        web?.frame = pageFrame
        scaffold?.frame = pageFrame
        if presented {
            web?.isHidden = false
        } else {
            scaffold?.isHidden = false
        }
        layoutTopBar(in: pageFrame, compact: false)
    }

    // Display metadata never participates in session selection.
    func showSource(_ source: [String: Any]) {
        func clean(_ key: String) -> String {
            let value = (source[key] as? String ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            return String(value.prefix(48))
        }
        sourceID = clean("id")
        sourceName = sourceID.isEmpty ? "" : clean("title")
        if sourceName.isEmpty { sourceName = sourceID }
        replyButton.toolTip = sourceID.isEmpty ? "追问 (⌘K)" : "追问 SuperA · " + sourceID + " (⌘K)"
        updateBarTitle()
        if presented { updateReplyPlaceholder() }
    }

    @objc private func togglePhases() {
        if phasePopover.isShown { phasePopover.close(); return }
        let rows = ["渲染明细"] + phases
        let controller = NSViewController()
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 212, height: 24 + 24 * rows.count))
        for (i, text) in rows.enumerated() {
            let label = NSTextField(labelWithString: text)
            label.font = i == 0 ? .boldSystemFont(ofSize: 13) : .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            label.frame = NSRect(x: 14, y: view.bounds.height - 32 - CGFloat(i * 24), width: 184, height: 18)
            view.addSubview(label)
        }
        controller.view = view
        phasePopover.contentViewController = controller
        phasePopover.show(relativeTo: phaseButton.bounds, of: phaseButton, preferredEdge: .minY)
    }

    private func updateBarTitle() {
        if minimized {
            let snippet = currentCardText
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            barTitle.stringValue = snippet.isEmpty ? "Lightfield · 已最小化" : "Lightfield · \(String(snippet.prefix(16)))"
        } else {
            barTitle.stringValue = sourceName.isEmpty ? (issuer?.name ?? "Lightfield") : "SuperA · " + sourceName
        }
    }

    private func layoutTopBar(in referenceFrame: NSRect, compact: Bool) {
        let btnSize: CGFloat = 24
        let gap: CGFloat = 4
        let padX: CGFloat = 10

        if compact {
            topBar.frame = referenceFrame
            replyButton.isHidden = true
            copyButton.isHidden = true
            setButtonSymbol(minimizeButton, name: "arrow.up.left.and.arrow.down.right", tint: NSColor(calibratedRed: 0.56, green: 0.90, blue: 0.83, alpha: 1))
            minimizeButton.toolTip = "展开卡片 (⌘M)"
        } else {
            topBar.frame = NSRect(
                x: referenceFrame.minX,
                y: referenceFrame.maxY,
                width: referenceFrame.width,
                height: Self.topBarHeight
            )
            replyButton.isHidden = false
            copyButton.isHidden = false
            setButtonSymbol(minimizeButton, name: "minus", tint: buttonInk)
            minimizeButton.toolTip = "最小化 (⌘M，双击标题栏)"
        }

        let barH = topBar.bounds.height
        let btnY = round((barH - btnSize) / 2)
        closeButton.frame = NSRect(x: topBar.bounds.width - padX - btnSize, y: btnY, width: btnSize, height: btnSize)
        minimizeButton.frame = NSRect(x: closeButton.frame.minX - gap - btnSize, y: btnY, width: btnSize, height: btnSize)
        copyButton.frame = NSRect(x: minimizeButton.frame.minX - gap - btnSize, y: btnY, width: btnSize, height: btnSize)
        replyButton.frame = NSRect(x: copyButton.frame.minX - gap - btnSize, y: btnY, width: btnSize, height: btnSize)

        voiceButton.isHidden = compact || onVoice == nil
        voiceButton.frame = NSRect(x: replyButton.frame.minX - gap - btnSize, y: btnY, width: btnSize, height: btnSize)
        phaseButton.isHidden = compact
        let neighbor = voiceButton.isHidden ? replyButton : voiceButton
        phaseButton.frame = NSRect(x: neighbor.frame.minX - gap - btnSize, y: btnY, width: btnSize, height: btnSize)
        originButton.isHidden = compact || issuer == nil
        originButton.frame = NSRect(x: phaseButton.frame.minX - gap - btnSize, y: btnY, width: btnSize, height: btnSize)
        let gripW: CGFloat = 16
        let gripH: CGFloat = 3
        dragGrip.frame = NSRect(x: padX + 2, y: round((barH - gripH) / 2), width: gripW, height: gripH)
        let titleX = dragGrip.frame.maxX + 8
        let leadingAction = originButton.isHidden ? phaseButton : originButton
        let rightLimit = (compact ? minimizeButton.frame.minX : leadingAction.frame.minX) - 8
        barTitle.frame = NSRect(x: titleX, y: round((barH - 16) / 2), width: max(0, rightLimit - titleX), height: 16)
        updateBarTitle()
        styleTopBar()
        footer.isHidden = compact
        if !compact { layoutFooter() }
    }

    // Reuse the existing, small first-frame sample. Never read pixels outside
    // this WebKit document or block presentation on a second render.
    private func matchEdges(_ image: NSImage) {
        guard let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let bitmap = NSBitmapImageRep(cgImage: pixels)
        func sample(_ row: Int) -> [NSColor] {
            let colors = (0...8).compactMap { i -> NSColor? in
                let x = (bitmap.pixelsWide - 1) * i / 8
                guard let c = bitmap.colorAt(x: x, y: row)?.usingColorSpace(.sRGB),
                      c.alphaComponent > 0.9 else { return nil }
                return c.withAlphaComponent(1)
            }
            return colors.count == 9 ? colors : []
        }
        if edgeColors.isEmpty { edgeColors = sample(0) }
        if bottomColors.isEmpty {
            // The last visible row of a scrolling page can run through a line
            // of text. Use only the two outer margins for the footer gradient.
            let bottom = sample(bitmap.pixelsHigh - 1)
            if let first = bottom.first, let last = bottom.last { bottomColors = [first, last] }
        }
        if !minimized { styleTopBar(); layoutFooter() }
    }

    private func ink(_ c: NSColor) -> NSColor {
        let light = 0.213*c.redComponent + 0.715*c.greenComponent + 0.072*c.blueComponent
        return light > 0.56 ? NSColor(white: 0.08, alpha: 1) : .white
    }

    private func styleTopBar() {
        guard let layer = topBar.layer as? CAGradientLayer else { return }
        let colors = minimized || edgeColors.isEmpty ? [Self.loadingColor, Self.loadingColor] : edgeColors
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.colors = colors.map { $0.cgColor }
        layer.cornerRadius = minimized ? Self.minimizedHeight / 2 : 14
        layer.maskedCorners = minimized ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner,
                                           .layerMinXMinYCorner, .layerMaxXMinYCorner]
                                        : [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        let labelInk = ink(colors.first!)
        barTitle.textColor = labelInk.withAlphaComponent(0.68)
        dragGrip.layer?.backgroundColor = labelInk.withAlphaComponent(0.38).cgColor
        buttonInk = ink(colors.last!).withAlphaComponent(0.82)
        closeButton.contentTintColor = buttonInk
        voiceButton.contentTintColor = voiceStatus == nil ? buttonInk : (ink(colors.last!) == .white ? .systemMint : .systemTeal)
        originButton.contentTintColor = buttonInk
        phaseButton.contentTintColor = buttonInk
        if !minimized { minimizeButton.contentTintColor = buttonInk }
        if !replyActive { replyButton.contentTintColor = buttonInk }
        copyButton.contentTintColor = buttonInk
        CATransaction.commit()
    }

    func controlTextDidChange(_ notification: Notification) {
        if notification.object as? NSTextField === replyInput { suggestedDraft = "" }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            closeReplyBar()
            return true
        }
        return false
    }

    func openReplyBarCapturingSelection() {
        guard !replyActive, let page = web else { return }
        // Request the selection while WebKit still has focus, but never gate
        // opening or typing on a round trip to its content process.
        replySession += 1
        let session = replySession
        if !page.isHidden {
            page.evaluateJavaScript("String(window.getSelection() || '').trim().slice(0, 480)") {
                [weak self, weak page] value, _ in
                guard let self, let page, self.web === page, self.replyActive,
                      self.replySession == session, let text = value as? String,
                      !text.isEmpty else { return }
                self.activeQuote = String(text.prefix(240))
                self.layoutFooter()
            }
        }
        openReplyBar(quote: "")
    }

    func openReplyBar(quote: String) {
        if minimized { restore() }
        countdown.cancel()
        activeQuote = String(quote.prefix(240))
        replyActive = true
        setButtonSymbol(replyButton, name: "bubble.left.and.text.bubble.right.fill", tint: NSColor(calibratedRed: 0.56, green: 0.90, blue: 0.83, alpha: 1))
        layoutFooter()
        // Presentations use orderFrontRegardless without activation. Only an
        // explicit reply requests the keyboard and the native IME field editor.
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(replyInput)
        let session = replySession
        DispatchQueue.main.async { [weak self] in
            guard let self, self.replyActive, self.replySession == session,
                  self.window.isKeyWindow, !self.editingReply else { return }
            self.window.makeFirstResponder(self.replyInput)
        }
    }

    func closeReplyBar() {
        guard replyActive else { return }
        replyActive = false
        replySession += 1
        window.makeFirstResponder(nil)
        activeQuote = ""
        setButtonSymbol(replyButton, name: "bubble.left.and.text.bubble.right", tint: buttonInk)
        layoutFooter()
        if let page = web {
            window.makeFirstResponder(page)
        }
    }

    private func updateReplyPlaceholder() {
        let hint = activeQuote.isEmpty
            ? (sourceName.isEmpty ? "继续追问…" : "追问 " + String(sourceName.prefix(16)) + "…")
            : "针对选中内容追问…"
        replyInput.placeholderAttributedString = NSAttributedString(
            string: hint,
            attributes: [
                .foregroundColor: replyInput.textColor!.withAlphaComponent(0.58),
                .font: NSFont.systemFont(ofSize: 13.0, weight: .regular),
            ]
        )
    }

    // Design height is a starting point. Keep the original type size and
    // leave room for both native bars and a quoted reply on this display.
    private func fitContent(_ cssHeight: CGFloat, in page: WKWebView) {
        guard cssHeight.isFinite, let area = window.screen?.visibleFrame ?? activeDisplayScreen()?.visibleFrame else { return }
        let limit = area.height - Self.topBarHeight - Self.bottomAreaHeight - 96
        let height = min(limit, ceil(cssHeight * page.pageZoom))
        let delta = height - baseCanvasFrame.height
        guard delta > 0.5 else { return }
        baseCanvasFrame.size.height = height
        if minimized {
            expandedFrame.size.height += delta
            return
        }
        var frame = window.frame
        frame.size.height += delta
        frame.origin.y = max(area.minY + 48, frame.origin.y - delta)
        window.setFrame(frame, display: false)
        var body = baseCanvasFrame
        body.origin.y += extraBottomHeight
        page.frame = body
        scaffold?.frame = body
        layoutTopBar(in: body, compact: false)
    }

    private func applyExtraBottomHeight(_ targetExtra: CGFloat) {
        let delta = targetExtra - extraBottomHeight
        guard abs(delta) > 0.5, let root = window.contentView else { return }
        extraBottomHeight = targetExtra
        var frame = window.frame
        frame.origin.y -= delta
        frame.size.height += delta
        if let area = window.screen?.visibleFrame {
            frame.origin.y = min(max(area.minY, frame.minY), area.maxY - frame.height)
        }
        window.setFrame(frame, display: true)
        root.frame = NSRect(origin: .zero, size: frame.size)
        let canvasY = Self.bottomAreaHeight + extraBottomHeight
        let pageFrame = NSRect(x: baseCanvasFrame.minX, y: canvasY, width: baseCanvasFrame.width, height: baseCanvasFrame.height)
        web?.frame = pageFrame
        scaffold?.frame = pageFrame
        layoutTopBar(in: pageFrame, compact: false)
    }

    private func layoutComposer(ink: NSColor) {
        replyBar.isHidden = !presented
        guard presented else { return }
        replyBar.frame = NSRect(x: 12, y: 10, width: footer.bounds.width - 24,
                                height: Self.composerHeight + (activeQuote.isEmpty ? 0 : 30))
        replyBar.layer?.backgroundColor = ink.withAlphaComponent(0.065).cgColor
        let accent = ink == .white ? NSColor(srgbRed: 0.41, green: 0.9, blue: 0.82, alpha: 1)
                                   : NSColor(srgbRed: 0.0, green: 0.39, blue: 0.34, alpha: 1)
        replyBar.layer?.borderColor = (replyActive ? accent.withAlphaComponent(0.65)
                                                    : ink.withAlphaComponent(0.18)).cgColor
        replyInput.textColor = ink
        replySendButton.contentTintColor = accent
        updateReplyPlaceholder()
        let hasQuote = !activeQuote.isEmpty
        let barW = replyBar.bounds.width
        let padX: CGFloat = 12
        let sendSize: CGFloat = 24
        if hasQuote {
            quoteChip.isHidden = false
            let chipY: CGFloat = 39
            quoteChip.frame = NSRect(x: padX, y: chipY, width: barW - padX * 2, height: 22)
            quoteLabel.stringValue = "「\(activeQuote)」"
            quoteLabel.frame = NSRect(x: 8, y: 3, width: quoteChip.bounds.width - 30, height: 16)
            quoteClearButton.frame = NSRect(x: quoteChip.bounds.width - 22, y: 2, width: 18, height: 18)
        } else {
            quoteChip.isHidden = true
        }
        let compact = barW < 360
        let buttonW: CGFloat = compact ? 28 : 82
        let title = compact ? (visualTurns ? "✦" : "✧") : (visualTurns ? "✦ 图文已开" : "✧ 连续图文")
        visualButton.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: visualTurns ? accent : ink.withAlphaComponent(0.72)])
        visualButton.layer?.backgroundColor = (visualTurns ? accent : ink).withAlphaComponent(visualTurns ? 0.15 : 0.06).cgColor
        visualButton.toolTip = visualTurns ? "关闭连续图文，恢复原文追问" : "连续图文 · 后续追问附带排版要求，可能增加用量"
        visualButton.frame = NSRect(x: barW - padX - sendSize - buttonW - 7, y: 7, width: buttonW, height: 24)
        replyInput.frame = NSRect(x: padX, y: 8, width: max(24, visualButton.frame.minX - padX - 6), height: 22)
        replySendButton.frame = NSRect(x: barW - padX - sendSize, y: 7, width: sendSize, height: sendSize)
    }

    func copyText() {
        let token = generation
        let fallbackText = currentCardText
        guard let page = web, !page.isHidden else {
            writeClipboard(fallbackText, token: token)
            return
        }
        let script = """
        (()=>{const sel=window.getSelection?String(window.getSelection()).trim():'';
        if(sel) return sel;
        if (document.querySelector('.lf-thread')) return '';
        return (document.body&&document.body.innerText)?document.body.innerText.trim():'';})()
        """
        page.evaluateJavaScript(script) { [weak self] value, _ in
            guard let self else { return }
            let picked = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self.writeClipboard(picked.isEmpty ? fallbackText : picked, token: token)
        }
    }

    private func selectAllText() {
        guard let page = web, !page.isHidden else { return }
        let script = """
        (()=>{const r=document.createRange();r.selectNodeContents(document.body);
        const s=window.getSelection();s.removeAllRanges();s.addRange(r);})()
        """
        page.evaluateJavaScript(script, completionHandler: nil)
    }

    private func writeClipboard(_ text: String, token: Int) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(cleaned, forType: .string)
        setButtonSymbol(copyButton, name: "checkmark", tint: .systemGreen)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.generation == token else { return }
            self.setButtonSymbol(self.copyButton, name: "doc.on.doc", tint: self.buttonInk)
        }
    }

    func dismiss() {
        onEndConversation?()
        let wasActive = web != nil || presented
        generation += 1
        countdown.cancel()
        minimized = false
        expandedFrame = .zero
        edgeColors = []
        bottomColors = []
        phasePopover.close()
        issuer = nil
        originButton.isHidden = true
        sourceName = ""
        sourceID = ""
        visualTurns = true
        pendingStatus = nil
        heldForConversation = false
        turnStatus = nil
        if replyActive {
            replyActive = false
            window.makeFirstResponder(nil)
        }
        activeQuote = ""
        extraBottomHeight = 0
        replyBar.isHidden = true
        replyInput.stringValue = ""
        web?.navigationDelegate = nil
        web?.stopLoading()
        web = nil
        plain = ""
        fullPlain = ""
        suggestedDraft = ""
        renderedText = ""
        lines.removeAll()
        scaffold = nil
        headline = nil
        preparing = false
        failure = nil
        presented = false
        window.orderOut(nil)
        window.contentView = nil
        footer.removeFromSuperview()
        topBar.removeFromSuperview()
        phases = []
        if wasActive {
            onStateChange?(false, "")
        }
    }

    private func fail(_ source: WKWebView) {
        guard source === web else { return }
        let fallback = failure
        dismiss()
        fallback?()
    }

    // A stream hint only contains dimensions. Start the WebKit process while the
    // model is still composing. Never load a partial document into the page.
    func prepare(width w: Int, height h: Int) {
        guard (240...1080).contains(w), (100...650).contains(h),
              let area = (activeDisplayScreen() ?? NSScreen.screens.first)?.visibleFrame else { return }
        if preparing && designSize == NSSize(width: w, height: h) { return }
        dismiss()
        preparing = true
        designSize = NSSize(width: w, height: h)
        let current = generation
        let chromeHeight = Self.bottomAreaHeight + Self.topBarHeight
        let scale = min(1, (area.width-32)/CGFloat(w), (area.height-chromeHeight-96)/CGFloat(h))
        let size = NSSize(width: ceil(CGFloat(w)*scale), height: ceil(CGFloat(h)*scale))
        let width = size.width
        let totalHeight = size.height + chromeHeight
        let bounds = NSRect(x: area.midX-width/2, y: area.midY-totalHeight/2,
                            width: width, height: totalHeight)
        let view = NSView(frame: NSRect(origin: .zero, size: bounds.size))
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let pageFrame = NSRect(x: (width-size.width)/2, y: Self.bottomAreaHeight, width: size.width, height: size.height)
        baseCanvasFrame = pageFrame
        extraBottomHeight = 0
        let page = LightfieldWebView(frame: pageFrame, configuration: config)
        page.navigationDelegate = self
        page.setValue(false, forKey: "drawsBackground")
        page.pageZoom = scale
        page.onCopy = { [weak self] in self?.copyText() }
        page.onSelectAll = { [weak self] in self?.selectAllText() }
        page.onSideAsk = { [weak self] in self?.openReplyBarCapturingSelection() }
        page.onMinimize = { [weak self] in self?.toggleMinimize() }
        page.onDismiss = { [weak self] in
            guard let self else { return }
            if self.replyActive { self.closeReplyBar() } else { self.dismiss() }
        }
        web = page
        window.ignoresMouseEvents = false
        window.sharingType = .readOnly
        window.setFrame(bounds, display: false)
        window.contentView = view
        page.isHidden = true
        view.addSubview(page)
        replyBar.isHidden = true
        view.addSubview(footer)

        setButtonSymbol(copyButton, name: "doc.on.doc", tint: buttonInk)
        setButtonSymbol(replyButton, name: "bubble.left.and.text.bubble.right", tint: buttonInk)
        layoutTopBar(in: pageFrame, compact: false)
        view.addSubview(topBar, positioned: .above, relativeTo: page)

        DispatchQueue.main.asyncAfter(deadline: .now()+0.10) { [weak self] in
            guard let self, self.generation == current, !self.presented else { return }
            self.showScaffold()
        }
        DispatchQueue.main.asyncAfter(deadline: .now()+15) { [weak self] in
            if self?.generation == current && self?.preparing == true { self?.dismiss() }
        }
    }

    private func showScaffold() {
        guard let page = web, let root = window.contentView else { return }
        let box = NSView(frame: page.frame)
        box.wantsLayer = true
        box.layer?.backgroundColor = Self.loadingColor.cgColor
        root.addSubview(box, positioned: .below, relativeTo: page)
        scaffold = box
        let w = box.bounds.width, h = box.bounds.height
        let inset = min(34, w*0.08)
        if preparing {
            // Three restrained placeholders, with no model text or fabricated progress.
            for (i, fraction) in [0.23, 0.78, 0.54].enumerated() {
                let line = CALayer()
                line.backgroundColor = (i == 0 ? NSColor.systemMint : NSColor.white)
                    .withAlphaComponent(i == 0 ? 0.75 : 0.19).cgColor
                let height: CGFloat = i == 0 ? 5 : 10
                line.cornerRadius = height/2
                line.frame = NSRect(x: inset, y: h/2 + CGFloat(1-i)*min(29, h*0.21),
                                    width: (w-2*inset)*fraction, height: height)
                lines.append(line)
                box.layer?.addSublayer(line)
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    let fade = CABasicAnimation(keyPath: "opacity")
                    fade.fromValue = 0
                    fade.toValue = 1
                    fade.duration = slowPreview ? 0.30 : 0.12
                    fade.beginTime = CACurrentMediaTime() + (slowPreview ? 0.22 : 0.055) * Double(i)
                    fade.fillMode = .backwards
                    line.add(fade, forKey: "appear")
                }
            }
        }
        let label = NSTextField(wrappingLabelWithString: "")
        let fontSize = min(25, max(16, h/7))
        label.font = .systemFont(ofSize: fontSize, weight: .medium)
        label.textColor = .white
        label.isSelectable = true
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = max(1, min(4, Int((h-26)/(fontSize*1.4))))
        label.frame = box.bounds.insetBy(dx: inset, dy: 12)
        label.isHidden = true
        box.addSubview(label)
        headline = label
        if preparing { updateStrip("正在准备画布…") } else { showText() }
        window.orderFrontRegardless()
    }

    private func showText() {
        guard let box = scaffold, let label = headline else { return }
        lines.forEach { $0.removeFromSuperlayer() }
        lines.removeAll()
        label.stringValue = plain
        let height = min(label.frame.height, label.cell?.cellSize(forBounds: label.bounds).height ?? label.frame.height)
        label.frame.size.height = ceil(height)
        label.frame.origin.y = round((box.bounds.height - label.frame.height)/2)
        label.isHidden = false
        updateStrip("正在排版…")
    }

    @discardableResult
    func show(_ data: [String: Any], duration: Int, fallback: @escaping () -> Void) -> Bool {
        guard let html = data["html"] as? String, !html.isEmpty, html.utf8.count <= 24000,
              let w = data["width"] as? Int, (240...1080).contains(w),
              let h = data["height"] as? Int, (100...650).contains(h),
              let request = data["requestMs"] as? Int, request >= 0,
              let validation = data["validationMs"] as? Double, validation.isFinite, validation >= 0 else { return false }
        started = now
        prepare(width: w, height: h)
        guard let page = web else { return false }
        preparing = false
        let source = data["origin"] as? [String: Any] ?? [:]
        issuer = CardOrigin(source: source, link: data["sourceURL"] as? String)
        originButton.toolTip = issuer?.hint
        originButton.setAccessibilityLabel(issuer?.hint)
        showSource(source)
        layoutTopBar(in: page.frame, compact: false)
        let current = generation
        failure = fallback
        self.duration = duration
        phases = slowPreview ? ["离线试映"] : []
        if !slowPreview && request > 0 { phases.append("回答 \(request) ms") }
        phases.append(String(format: "图文校验 %.2f ms", validation))
        plain = data["plain"] as? String ?? ""
        fullPlain = plain
        renderedText = plain
        showText()
        let doc = """
        <!doctype html><html lang="zh"><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-src 'none'; object-src 'none'">
        <style>
        *{box-sizing:border-box}
        body{margin:0;overflow-x:hidden;overflow-y:auto;overflow-wrap:anywhere;font:20px/1.55 'PingFang SC',sans-serif;cursor:text}
        body,body *{-webkit-user-select:text!important;user-select:text!important}
        svg,svg *{pointer-events:none}
        svg text,svg tspan{pointer-events:visiblePainted!important;cursor:text}
        [data-lf-select],[data-lf-select] *{-webkit-user-select:all!important;user-select:all!important;cursor:pointer}
        span[data-lf-ask]{display:inline-block;cursor:pointer;padding:5px 11px;border-radius:16px;
          border:1px solid currentColor;font:500 13px/1.55 -apple-system,PingFang SC}
        span[data-lf-ask]::after{content:" ↗";opacity:.75}
        span[data-lf-ask]:hover{background:color-mix(in srgb,currentColor 11%,transparent)}
        summary,summary *{cursor:pointer}
        summary:hover,summary:focus-visible,[data-lf-select]:hover{outline:2px solid #50bda9;outline-offset:-2px;border-radius:5px}
        ::selection{background:#1263b9;color:white;fill:white}
        </style>
        <body>\(html)</body></html>
        """
        // Rich replies can add suggestions even when the opening page had none.
        page.onSuggestion = { [weak self, weak page] text, topic in
            guard let self, let page, self.web === page, self.presented, !self.minimized else { return }
            let editor = self.replyInput.currentEditor() as? NSTextView
            guard editor?.hasMarkedText() != true else { return }
            if !topic.isEmpty {
                self.openReplyBar(quote: topic)
                return
            }
            let draft = editor?.string ?? self.replyInput.stringValue
            // Preserve hand-edited drafts, including text left after Escape.
            guard draft.isEmpty || draft == self.suggestedDraft else {
                self.openReplyBar(quote: self.activeQuote)
                return
            }
            self.suggestedDraft = text
            self.replyInput.stringValue = text
            self.openReplyBar(quote: self.activeQuote)
            if let field = self.replyInput.currentEditor() {
                field.string = text
                field.selectedRange = NSRange(location: field.string.utf16.count, length: 0)
            }
        }
        page.loadHTMLString(doc, baseURL: nil)
        DispatchQueue.main.asyncAfter(deadline: .now()+3) { [weak self, weak page] in
            guard let self, let page, self.generation == current, !self.presented else { return }
            self.fail(page)
        }
        return true
    }

    func setTurnStatus(_ message: String?) {
        turnStatus = message
        layoutFooter()
    }

    func appendTurn(question: String, answer: String, visual: [Any]? = nil) {
        guard let page = web, presented else { return }
        // The original document, selection, window, and any draft stay alive.
        // Both arguments are data. Never evaluate model output as HTML or JS.
        let edge = bottomColors.first ?? Self.loadingColor
        let rgb = [edge.redComponent, edge.greenComponent, edge.blueComponent].map { Int($0 * 255) }
        let args: [String: Any] = ["question": question, "answer": answer, "visual": visual ?? [],
                                   "dark": ink(edge) == .white, "rgb": rgb]
        turnStatus = nil
        layoutFooter()
        page.callAsyncJavaScript(TurnLayout.append, arguments: args,
                                 in: nil, in: .defaultClient) { [weak self, weak page] result in
            guard let self, let page, self.web === page else { return }
            guard case .success(let value) = result, let height = value as? NSNumber else {
                self.setTurnStatus("回复显示失败，请在 SuperA 查看")
                return
            }
            self.renderedText += "\n\n" + question + "\n" + answer
            let limit = (self.window.screen?.visibleFrame.height ?? 900) * 0.62
            self.fitContent(min(CGFloat(height.doubleValue), limit / page.pageZoom), in: page)
            self.onStateChange?(true, self.currentCardText)
        }
    }

    private func updateStrip(_ pending: String? = nil) {
        pendingStatus = pending
        layoutFooter()
    }

    // Status and composer share a native footer outside the WebKit viewport.
    private func layoutFooter() {
        guard !minimized, let page = web, let layer = footer.layer as? CAGradientLayer else { return }
        let status = turnStatus ?? voiceStatus ?? pendingStatus
        let showRow = status != nil || !countdownText.isEmpty
        // Keep the web viewport and top edge fixed when the status row folds.
        let base = showRow || !presented ? Self.bottomAreaHeight : Self.composerHeight + 20
        let target = base + (activeQuote.isEmpty ? 0 : 30) - Self.bottomAreaHeight
        if abs(target - extraBottomHeight) > 0.5 {
            applyExtraBottomHeight(target)
            return
        }
        let width = page.frame.width, height = page.frame.minY
        let colors = bottomColors.isEmpty ? [Self.loadingColor, Self.loadingColor] : bottomColors
        let left = ink(colors.first!), right = ink(colors.last!)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        footer.frame = NSRect(x: page.frame.minX, y: 0, width: width, height: height)
        layer.colors = colors.map { $0.cgColor }
        separator.frame = CGRect(x: 14, y: height - 1, width: max(0, width - 28), height: 1)
        separator.backgroundColor = left.withAlphaComponent(0.11).cgColor
        CATransaction.commit()
        layoutComposer(ink: left)
        timerLabel.isHidden = countdownText.isEmpty
        countdown.inlineColor = right.withAlphaComponent(0.72)
        timing.textColor = left.withAlphaComponent(0.66)
        let timerWidth: CGFloat = timerLabel.isHidden ? 0 : 92
        let y = presented ? height - (Self.statusHeight + 16) / 2 : round((height - 16) / 2)
        timerLabel.frame = NSRect(x: width - 14 - timerWidth, y: y, width: timerWidth, height: 16)
        timing.frame = NSRect(x: 14, y: y, width: max(0, width - 28 - timerWidth), height: 16)
        timing.isHidden = !showRow
        timing.stringValue = status ?? (sourceID.isEmpty ? "输入时停止倒计时" : "回复到 " + sourceName)
        timing.toolTip = timing.stringValue
        phaseButton.isEnabled = pendingStatus == nil && !phases.isEmpty
        phaseButton.toolTip = (["渲染明细"] + phases).joined(separator: "\n")
    }

    func webView(_ page: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let initial = action.targetFrame?.isMainFrame == true && action.navigationType == .other
            && action.request.url?.absoluteString == "about:blank"
        decisionHandler(initial ? .allow : .cancel)
    }

    func webView(_ page: WKWebView, didFinish navigation: WKNavigation!) {
        guard web === page, !presented else { return }
        // Only this fixed host-side probe runs. Measure text before sizing the native window.
        let motion = slowPreview ? (duration: 420, stagger: 95, limit: 18)
                                 : (duration: 125, stagger: 21, limit: 5)
        let probe = """
        (()=>{const b=document.body;
        const txt=(b.innerText||'').trim();
        if (!txt) return null;
        // A fixed-height card with overflow:hidden can report a perfectly
        // fitting document while its children extend below the viewport.
        // Relax overflowing text boxes inside out. Ignore decorative SVG.
        const boxes=Array.from(b.querySelectorAll('*'));
        const disclosures=b.querySelector('details');
        for (const el of boxes.reverse()) {
          if (!(el instanceof HTMLElement)) continue;
          if (el.scrollHeight<=el.clientHeight+1 && !(disclosures && el.querySelector('details'))) continue;
          if (!el.textContent.trim()) continue;
          const css=getComputedStyle(el);
          if (css.display==='inline' || css.overflowY==='scroll') continue;
          const h=el.offsetHeight;
          el.style.setProperty('max-height','none','important');
          el.style.setProperty('height','auto','important');
          el.style.setProperty('min-height',h+'px','important');
          if (el.scrollHeight>el.clientHeight+1) {
            const border=el.offsetHeight-el.clientHeight;
            el.style.setProperty('min-height',(el.scrollHeight+border)+'px','important');
          }
        }
        if (b.scrollWidth>innerWidth+2) return null;
        // Join a full-width painted card to the native bar. Leave inset art alone.
        let solid=null, joinedBottom=false;
        const card=b.firstElementChild;
        if (card) {
          const r=card.getBoundingClientRect(), css=getComputedStyle(card);
          if (Math.abs(r.left)<1 && Math.abs(r.top)<1 && Math.abs(r.right-innerWidth)<1 &&
              (css.backgroundImage!=='none' || css.backgroundColor!=='rgba(0, 0, 0, 0)')) {
            if (css.backgroundImage==='none' && css.backgroundColor.startsWith('rgb('))
              solid=css.backgroundColor.slice(4,-1).split(',').map(Number);
            card.style.setProperty('border-top-left-radius','0','important');
            card.style.setProperty('border-top-right-radius','0','important');
            // Preserve the full painted edge whether the card needs to
            // grow to its content or fill an otherwise transparent tail.
            if (b.childElementCount===1) {
              if (r.bottom<innerHeight)
                card.style.setProperty('min-height',innerHeight+'px','important');
              joinedBottom=true;
              card.style.setProperty('border-bottom-left-radius','0','important');
              card.style.setProperty('border-bottom-right-radius','0','important');
            }
          }
        }
        // A disclosure at the lower edge should reveal its contents on the first click.
        b.addEventListener('toggle', e => {
          const el = e.target;
          if (el.tagName === 'DETAILS' && el.open) {
            el.scrollIntoView({block: el.offsetHeight > innerHeight ? 'start' : 'nearest'});
          }
        }, true);
        // The answer and all text remain readable immediately. Only decorative shapes enter in sequence.
        if (!matchMedia('(prefers-reduced-motion: reduce)').matches) {
          const shapes=b.querySelectorAll('svg :is(path,circle,ellipse,rect,line,polyline,polygon)');
          Array.from(shapes).slice(0,24).forEach((node,i) => {
            if (!node.closest('defs') && node.animate)
              node.animate([{opacity:0},{}],{duration:\(motion.duration),
                delay:Math.min(i,\(motion.limit))*\(motion.stagger),fill:'backwards'});
          });
        }
        const height=Math.max(b.scrollHeight,document.documentElement.scrollHeight);
        return {text:txt.slice(0,2400),solid,joinedBottom,height}})()
        """
        page.evaluateJavaScript(probe) { [weak self, weak page] value, _ in
            guard let self, let page, self.web === page else { return }
            guard let result = value as? [String: Any],
                  let bodyText = result["text"] as? String, !bodyText.isEmpty else { self.fail(page); return }
            // Use the original sRGB color before presentation for solid surfaces.
            // Gradients and SVG backgrounds use the existing frame sample below.
            if let rgb = result["solid"] as? [NSNumber], rgb.count == 3 {
                let c = rgb.map { CGFloat($0.doubleValue) / 255 }
                let fill = NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 1)
                self.edgeColors = [fill, fill]
                if result["joinedBottom"] as? Bool == true { self.bottomColors = [fill, fill] }
                if !self.minimized { self.styleTopBar() }
            }
            if let height = result["height"] as? NSNumber {
                self.fitContent(CGFloat(height.doubleValue), in: page)
            }
            self.renderedText = bodyText
            self.phases.append(String(format: "WebKit 排版 %.1f ms", self.now - self.started))
            self.scaffold?.removeFromSuperview()
            self.scaffold = nil
            self.headline = nil
            self.plain = ""
            if !self.minimized {
                page.isHidden = false
            }
            self.presented = true
            self.updateBarTitle()
            if self.duration > 0, !self.replyActive, !self.minimized, !self.heldForConversation {
                let current = self.generation
                self.countdown.start(seconds: Double(self.duration)) { [weak self] in
                    guard let self, self.generation == current, !self.replyActive, !self.minimized else { return }
                    self.dismiss()
                }
            }
            self.updateStrip("正在采样首帧…")
            self.window.orderFrontRegardless()
            if !self.minimized { self.onPresented?() }
            self.onStateChange?(true, self.currentCardText)
            // Collect timings after presentation. A diagnostic failure must never
            // hide a valid answer or affect its lifetime.
            let draw = self.now
            // Ask WebKit for a composited frame of our own markup, not a screen capture.
            let snapshot = WKSnapshotConfiguration()
            snapshot.snapshotWidth = 96
            page.takeSnapshot(with: snapshot) { [weak self, weak page] image, _ in
                guard let self, let page, self.web === page else { return }
                self.phases.append(image == nil ? "首帧未采样" : String(format: "首帧采样 %.1f ms", self.now-draw))
                if let image, self.edgeColors.isEmpty || self.bottomColors.isEmpty { self.matchEdges(image) }
                self.updateStrip()
                self.lastPhases = self.phases
                self.onDisplay?(self.phases)
            }
        }
    }

    func webView(_ page: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(page) }
    func webView(_ page: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail(page) }
    func webViewWebContentProcessDidTerminate(_ page: WKWebView) { fail(page) }
}
