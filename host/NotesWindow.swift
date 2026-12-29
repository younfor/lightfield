import AppKit
import Foundation
import QuartzCore

// Always-on-top editable Markdown / task scratchpad floating window
// (inspired by original Skydive's SkydiveNotesWindow / Keep Notes Window on Top),
// with unified uiStyle theming, frame persistence, and live lightweight Markdown syntax styling.
final class FloatingNotesWindow: NSObject, NSTextViewDelegate, NSWindowDelegate {
    let window: NSPanel
    var present: (NSPanel) -> Void = { $0.orderFrontRegardless() }
    var onSave: ((String) -> Void)?
    private(set) var isOpen: Bool = false
    private(set) var keepOnTop: Bool = true
    private(set) var text: String = ""
    private(set) var theme: PanelTheme = PanelTheme()
    let textView = NSTextView()
    private var rootView: NSVisualEffectView?
    private var titleLabel: NSTextField?
    private var scrollView: NSScrollView?
    private let pinButton = NSButton()
    private let copyButton = NSButton()
    private let closeButton = NSButton()
    private var copiedHint: Bool = false
    private let storeURL: URL
    private let frameURL: URL
    private var isStyling: Bool = false
    private(set) var previewMode: Bool = false
    private let previewButton = NSButton()
    private let previewView = NSTextView()

    init(storeURL: URL? = nil) {
        #if PANEL_CHECKS
        let tmp = FileManager.default.temporaryDirectory
        let pid = ProcessInfo.processInfo.processIdentifier
        let defaultURL = tmp.appendingPathComponent("skydive-panel-checks-notes-\(pid).md")
        self.frameURL = tmp.appendingPathComponent("skydive-panel-checks-notes-frame-\(pid).json")
        #else
        let baseDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/state/skydive", isDirectory: true)
        let defaultURL = baseDir.appendingPathComponent("notes.md")
        self.frameURL = baseDir.appendingPathComponent("notes_window.json")
        #endif
        self.storeURL = storeURL ?? defaultURL
        window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 348, height: 332),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered, defer: false
        )
        super.init()
        window.title = "SkyDive · 便签"
        window.delegate = self
        window.isFloatingPanel = true
        window.isMovableByWindowBackground = true
        window.becomesKeyOnlyIfNeeded = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        window.sharingType = .none
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = NSSize(width: 240, height: 180)
        loadFromDisk()
        restoreSavedFrame()
        buildUI()
        applyMarkdownHighlighting()
    }

    private func loadFromDisk() {
        if let saved = try? String(contentsOf: storeURL, encoding: .utf8) {
            text = saved
        }
    }

    private func persistToDisk() {
        do {
            try FileManager.default.createDirectory(
                at: storeURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try text.write(to: storeURL, atomically: true, encoding: .utf8)
        } catch {}
    }

    private func saveFrameToDisk() {
        let f = window.frame
        let obj: [String: Double] = ["x": f.origin.x, "y": f.origin.y, "w": f.size.width, "h": f.size.height]
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return }
        try? FileManager.default.createDirectory(at: frameURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: frameURL, options: .atomic)
    }

    private func restoreSavedFrame() {
        guard let data = try? Data(contentsOf: frameURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Double],
              let x = obj["x"], let y = obj["y"], let w = obj["w"], let h = obj["h"],
              w >= 240, h >= 180 else { return }
        let saved = NSRect(x: x, y: y, width: w, height: h)
        if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(saved) }) {
            window.setFrame(saved, display: false)
        }
    }

    func windowDidMove(_ notification: Notification) { saveFrameToDisk() }
    func windowDidResize(_ notification: Notification) { saveFrameToDisk() }

    private func buildUI() {
        let w = window.frame.width
        let h = window.frame.height
        let scale = window.screen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let root = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        root.autoresizingMask = [.width, .height]
        root.material = .hudWindow
        root.blendingMode = .behindWindow
        root.state = .active
        root.wantsLayer = true
        styleRoundedLayer(root.layer, radius: 14, continuous: true, scale: scale, mask: true)
        rootView = root

        let headerH: CGFloat = 34
        let header = NSView(frame: NSRect(x: 0, y: h - headerH, width: w, height: headerH))
        header.autoresizingMask = [.width, .minYMargin]
        let title = NSTextField(labelWithString: "📝 SkyDive 便签")
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.frame = NSRect(x: 12, y: 8, width: 170, height: 18)
        header.addSubview(title)
        titleLabel = title

        func cfgBtn(_ b: NSButton, _ label: String, _ sel: Selector, x: CGFloat, width: CGFloat) {
            b.title = label
            b.target = self
            b.action = sel
            b.isBordered = false
            b.wantsLayer = true
            b.layer?.cornerRadius = 7
            b.frame = NSRect(x: x, y: 6, width: width, height: 22)
            b.autoresizingMask = [.minXMargin]
            header.addSubview(b)
        }
        cfgBtn(closeButton, "✕", #selector(closeClicked), x: w - 34, width: 24)
        cfgBtn(copyButton, "复制", #selector(copyClicked), x: w - 82, width: 42)
        cfgBtn(pinButton, keepOnTop ? "置顶" : "普通", #selector(togglePinClicked), x: w - 130, width: 42)
        cfgBtn(previewButton, "预览", #selector(togglePreviewClicked), x: w - 178, width: 42)
        root.addSubview(header)

        let scroll = NSScrollView(frame: NSRect(x: 10, y: 10, width: w - 20, height: h - headerH - 14))
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 9
        scrollView = scroll

        textView.frame = NSRect(x: 0, y: 0, width: scroll.frame.width, height: scroll.frame.height)
        textView.autoresizingMask = [.width]
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 13.5, weight: .regular)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.delegate = self
        textView.string = text
        previewView.frame = textView.frame
        previewView.autoresizingMask = [.width]
        previewView.isEditable = false
        previewView.isSelectable = true
        previewView.drawsBackground = false
        previewView.textContainerInset = NSSize(width: 8, height: 8)
        scroll.documentView = previewMode ? previewView : textView
        root.addSubview(scroll)

        window.contentView = root
        applyTheme(theme)
    }

    func applyTheme(_ newTheme: PanelTheme) {
        theme = newTheme
        window.appearance = NSAppearance(named: theme.isLight ? .aqua : .darkAqua)
        rootView?.appearance = window.appearance
        rootView?.layer?.backgroundColor = theme.surfaceBg.cgColor
        rootView?.layer?.borderWidth = 1.0
        rootView?.layer?.borderColor = theme.borderColor.cgColor
        titleLabel?.textColor = theme.textColor.withAlphaComponent(0.92)
        scrollView?.backgroundColor = theme.rowBg
        textView.textColor = theme.textColor
        textView.insertionPointColor = theme.accentColor
        let btnBg = theme.isLight ? NSColor.black.withAlphaComponent(0.08).cgColor : NSColor.white.withAlphaComponent(0.10).cgColor
        for b in [previewButton, pinButton, copyButton, closeButton] { b.layer?.backgroundColor = btnBg }
        previewButton.attributedTitle = NSAttributedString(string: previewMode ? "编辑" : "预览", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: previewMode ? theme.accentColor : theme.textColor,
        ])
        closeButton.attributedTitle = NSAttributedString(string: "✕", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: theme.textColor,
        ])
        copyButton.attributedTitle = NSAttributedString(string: copiedHint ? "已复制" : "复制", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: copiedHint ? PanelPalette.green : theme.textColor,
        ])
        pinButton.attributedTitle = NSAttributedString(string: keepOnTop ? "置顶" : "普通", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: keepOnTop ? PanelPalette.green : theme.textColor,
        ])
        applyMarkdownHighlighting()
        if previewMode { refreshPreviewView() }
    }

    private func refreshPreviewView() {
        let style = MarkdownRenderer.Style(
            baseFontSize: 13.5,
            baseWeight: .regular,
            textColor: theme.textColor,
            accentColor: theme.accentColor,
            hintColor: theme.hintColor,
            codeBgColor: theme.isLight ? NSColor.black.withAlphaComponent(0.07) : NSColor.white.withAlphaComponent(0.10),
            lineSpacing: 3.5,
            paragraphSpacing: 4.5
        )
        previewView.textStorage?.setAttributedString(MarkdownRenderer.render(text, style: style))
    }

    func setPreviewMode(_ enabled: Bool) {
        previewMode = enabled
        if previewMode {
            refreshPreviewView()
            scrollView?.documentView = previewView
        } else {
            textView.string = text
            applyMarkdownHighlighting()
            scrollView?.documentView = textView
        }
        previewButton.attributedTitle = NSAttributedString(string: previewMode ? "编辑" : "预览", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: previewMode ? theme.accentColor : theme.textColor,
        ])
    }

    @objc private func togglePreviewClicked() {
        setPreviewMode(!previewMode)
    }

    /// Lightweight live Markdown syntax highlighting while keeping smooth plain-text editing.
    private func applyMarkdownHighlighting() {
        guard !isStyling, let storage = textView.textStorage else { return }
        isStyling = true
        defer { isStyling = false }
        let full = storage.string as NSString
        let fullRange = NSRange(location: 0, length: full.length)
        guard fullRange.length > 0 else { return }

        let baseFont = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        let h1Font = NSFont.systemFont(ofSize: 15.5, weight: .bold)
        let h2Font = NSFont.systemFont(ofSize: 14.2, weight: .semibold)
        let monoFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 3.0

        storage.beginEditing()
        storage.setAttributes([
            .font: baseFont,
            .foregroundColor: theme.textColor,
            .paragraphStyle: para,
        ], range: fullRange)

        var pos = 0
        while pos < full.length {
            let lineRange = full.lineRange(for: NSRange(location: pos, length: 0))
            let line = full.substring(with: lineRange)
            if line.hasPrefix("# ") {
                storage.addAttributes([.font: h1Font, .foregroundColor: theme.accentColor], range: lineRange)
            } else if line.hasPrefix("## ") || line.hasPrefix("### ") {
                storage.addAttributes([.font: h2Font, .foregroundColor: theme.accentColor], range: lineRange)
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                let bullet = NSRange(location: lineRange.location, length: min(2, lineRange.length))
                storage.addAttribute(.foregroundColor, value: theme.accentColor, range: bullet)
            } else if line.hasPrefix("> ") {
                storage.addAttribute(.foregroundColor, value: theme.hintColor, range: lineRange)
            }
            pos = NSMaxRange(lineRange)
        }
        if let boldRe = try? NSRegularExpression(pattern: "\\*\\*[^*\\n]+\\*\\*") {
            let boldFont = NSFont.systemFont(ofSize: 13.5, weight: .bold)
            for m in boldRe.matches(in: storage.string, range: fullRange) {
                storage.addAttribute(.font, value: boldFont, range: m.range)
            }
        }
        if let codeRe = try? NSRegularExpression(pattern: "`[^`\\n]+`") {
            for m in codeRe.matches(in: storage.string, range: fullRange) {
                storage.addAttributes([
                    .font: monoFont,
                    .foregroundColor: theme.accentColor,
                    .backgroundColor: theme.rowBg,
                ], range: m.range)
            }
        }
        storage.endEditing()
    }

    func textDidChange(_ notification: Notification) {
        text = textView.string
        applyMarkdownHighlighting()
        persistToDisk()
        onSave?(text)
    }

    func setContent(_ content: String, append: Bool = false) {
        if append && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text = text.trimmingCharacters(in: .newlines) + "\n\n" + content
        } else {
            text = content
        }
        textView.string = text
        applyMarkdownHighlighting()
        if previewMode { refreshPreviewView() }
        persistToDisk()
        onSave?(text)
    }

    func setKeepOnTop(_ onTop: Bool) {
        keepOnTop = onTop
        window.level = onTop ? .floating : .normal
        pinButton.attributedTitle = NSAttributedString(string: onTop ? "置顶" : "普通", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: onTop ? PanelPalette.green : theme.textColor,
        ])
    }

    func handle(_ payload: [String: Any]) {
        if let pin = payload["keepOnTop"] as? Bool { setKeepOnTop(pin) }
        if let prev = payload["preview"] as? Bool { setPreviewMode(prev) }
        let action = (payload["action"] as? String ?? "open").lowercased()
        if let content = (payload["content"] as? String) ?? (payload["text"] as? String) {
            setContent(content, append: action == "append" || (payload["append"] as? Bool ?? false))
        }
        switch action {
        case "close", "hide": close()
        case "toggle": toggle()
        case "clear":
            setContent("", append: false)
        default:
            open()
        }
    }

    func open() {
        if window.frame.origin == .zero, let bounds = activeDisplayScreen()?.visibleFrame {
            window.setFrameOrigin(NSPoint(x: bounds.maxX - window.frame.width - 24,
                                          y: bounds.maxY - window.frame.height - 76))
        }
        isOpen = true
        present(window)
    }

    func close() {
        isOpen = false
        window.orderOut(nil)
    }

    func toggle() {
        if isOpen { close() } else { open() }
    }

    @objc private func closeClicked() { close() }
    @objc private func togglePinClicked() { setKeepOnTop(!keepOnTop) }
    @objc private func copyClicked() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        copiedHint = true
        copyButton.attributedTitle = NSAttributedString(string: "已复制", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: PanelPalette.green,
        ])
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            guard let self else { return }
            self.copiedHint = false
            self.copyButton.attributedTitle = NSAttributedString(string: "复制", attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: self.theme.textColor,
            ])
        }
    }
}
