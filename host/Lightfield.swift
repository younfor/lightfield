import AppKit
import WebKit

/// WKWebView subclass for Lightfield that enables single-click text selection,
/// Option-drag window movement, Cmd+C / Cmd+A copy/select-all in accessory apps
/// without an Edit menu, and Esc to dismiss.
final class LightfieldWebView: WKWebView {
    var onCopy: (() -> Void)?
    var onSelectAll: (() -> Void)?
    var onDismiss: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.option) {
            window?.performDrag(with: event)
            return
        }
        window?.makeKey()
        super.mouseDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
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

/// One static, selectable desktop answer with native Copy & Close controls,
/// in the same capture-excluded process as the pill.
/// The timing strip and action buttons are native UI. Markup cannot write timing values or call Swift.
final class Lightfield: NSObject, WKNavigationDelegate {
    let window = Panel("SkyDive · Lightfield", size: NSSize(width: 640, height: 300))
    let closeButton = NSButton()
    let copyButton = NSButton()
    private var web: LightfieldWebView?
    private var designSize = NSSize.zero
    private var scaffold: NSView?
    private var headline: NSTextField?
    private var lines: [CALayer] = []
    private var plain = ""
    private var fullPlain = ""
    private(set) var preparing = false
    private var started = 0.0
    private var generation = 0
    private var duration = 0
    private var presented = false
    private var failure: (() -> Void)?
    private let timing = NSTextField(labelWithString: "")
    private var phases: [String] = []
    private(set) var lastPhases: [String] = []
    var onDisplay: (([String]) -> Void)?
    var active: Bool { web != nil }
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
        window.hasShadow = false
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        timing.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        timing.textColor = NSColor(white: 0.98, alpha: 1)
        timing.alignment = .center
        timing.wantsLayer = true
        timing.layer?.backgroundColor = NSColor(calibratedRed: 0.065, green: 0.12, blue: 0.17, alpha: 0.96).cgColor
        timing.layer?.cornerRadius = 10
        configureActionButton(closeButton, symbolName: "xmark", tooltip: "关闭 (Esc)", action: #selector(closeClicked))
        configureActionButton(copyButton, symbolName: "doc.on.doc", tooltip: "复制文字 (可选中后 ⌘C)", action: #selector(copyClicked))
    }

    private func configureActionButton(_ button: NSButton, symbolName: String, tooltip: String, action: Selector) {
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.title = ""
        button.toolTip = tooltip
        button.target = self
        button.action = action
        button.wantsLayer = true
        button.layer?.backgroundColor = NSColor(calibratedRed: 0.05, green: 0.10, blue: 0.15, alpha: 0.78).cgColor
        button.layer?.cornerRadius = 14
        button.layer?.borderWidth = 1
        button.layer?.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor
        setButtonSymbol(button, name: symbolName, tint: NSColor(white: 0.96, alpha: 0.95))
    }

    private func setButtonSymbol(_ button: NSButton, name: String, tint: NSColor) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        if let img = NSImage(systemSymbolName: name, accessibilityDescription: button.toolTip)?
            .withSymbolConfiguration(cfg) {
            img.isTemplate = true
            button.image = img
            button.contentTintColor = tint
        } else {
            button.title = name == "xmark" ? "×" : "复制"
        }
    }

    @objc private func closeClicked() {
        dismiss()
    }

    @objc private func copyClicked() {
        copyText()
    }

    func copyText() {
        let token = generation
        let fallbackText = fullPlain.isEmpty ? plain : fullPlain
        guard let page = web, !page.isHidden else {
            writeClipboard(fallbackText, token: token)
            return
        }
        let script = """
        (()=>{const sel=window.getSelection?String(window.getSelection()).trim():'';
        if(sel) return sel;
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
            self.setButtonSymbol(self.copyButton, name: "doc.on.doc", tint: NSColor(white: 0.96, alpha: 0.95))
        }
    }

    func dismiss() {
        generation += 1
        web?.navigationDelegate = nil
        web?.stopLoading()
        web = nil
        plain = ""
        fullPlain = ""
        lines.removeAll()
        scaffold = nil
        headline = nil
        preparing = false
        failure = nil
        presented = false
        window.orderOut(nil)
        window.contentView = nil
        timing.removeFromSuperview()
        closeButton.removeFromSuperview()
        copyButton.removeFromSuperview()
        phases = []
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
        let scale = min(1, (area.width-32)/CGFloat(w), (area.height-110)/CGFloat(h))
        let size = NSSize(width: ceil(CGFloat(w)*scale), height: ceil(CGFloat(h)*scale))
        let width = min(area.width-16, max(size.width, 600))
        let bounds = NSRect(x: area.midX-width/2, y: area.midY-(size.height+42)/2,
                            width: width, height: size.height+42)
        let view = NSView(frame: NSRect(origin: .zero, size: bounds.size))
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let pageFrame = NSRect(x: (width-size.width)/2, y: 42, width: size.width, height: size.height)
        let page = LightfieldWebView(frame: pageFrame, configuration: config)
        page.navigationDelegate = self
        page.setValue(false, forKey: "drawsBackground")
        page.pageZoom = scale
        page.onCopy = { [weak self] in self?.copyText() }
        page.onSelectAll = { [weak self] in self?.selectAllText() }
        page.onDismiss = { [weak self] in self?.dismiss() }
        web = page
        window.ignoresMouseEvents = false
        window.setFrame(bounds, display: false)
        window.contentView = view
        page.isHidden = true
        view.addSubview(page)
        timing.frame = NSRect(x: 0, y: 2, width: width, height: 28)
        timing.isHidden = true
        view.addSubview(timing)

        // Top-right native Copy & Close pills anchored inside the canvas corner.
        let btnSize: CGFloat = 28
        let margin: CGFloat = 12
        closeButton.frame = NSRect(
            x: pageFrame.maxX - btnSize - margin,
            y: pageFrame.maxY - btnSize - margin,
            width: btnSize,
            height: btnSize
        )
        copyButton.frame = NSRect(
            x: closeButton.frame.minX - btnSize - 8,
            y: closeButton.frame.minY,
            width: btnSize,
            height: btnSize
        )
        setButtonSymbol(copyButton, name: "doc.on.doc", tint: NSColor(white: 0.96, alpha: 0.95))
        view.addSubview(copyButton, positioned: .above, relativeTo: page)
        view.addSubview(closeButton, positioned: .above, relativeTo: copyButton)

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
        box.layer?.backgroundColor = NSColor(calibratedRed: 0.065, green: 0.116, blue: 0.16, alpha: 0.89).cgColor
        box.layer?.cornerRadius = min(26, page.frame.height/5)
        box.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        box.layer?.borderWidth = 1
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
        if !preparing { showText() }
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
        let current = generation
        failure = fallback
        self.duration = duration
        phases = ["回答 \(request) ms", String(format: "图文校验 %.2f ms", validation)]
        if slowPreview { phases[0] = "离线试映" }
        plain = data["plain"] as? String ?? ""
        fullPlain = plain
        showText()
        let doc = """
        <!doctype html><html lang="zh"><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-src 'none'; object-src 'none'">
        <style>*{box-sizing:border-box}body{margin:0;overflow:hidden;overflow-wrap:anywhere;font:20px/1.55 'PingFang SC',sans-serif;-webkit-user-select:text;user-select:text;cursor:text}svg{pointer-events:none;-webkit-user-select:none;user-select:none}::selection{background:rgba(142,229,212,0.38);color:#fff}</style>
        <body>\(html)</body></html>
        """
        page.loadHTMLString(doc, baseURL: nil)
        DispatchQueue.main.asyncAfter(deadline: .now()+3) { [weak self, weak page] in
            guard let self, let page, self.generation == current, !self.presented else { return }
            self.fail(page)
        }
        return true
    }

    private func updateStrip(_ pending: String? = nil) {
        if pending != nil { timing.isHidden = false }
        timing.stringValue = (phases + (pending.map { [$0] } ?? [])).joined(separator: "    →    ")
        timing.sizeToFit()
        let width = min(window.frame.width, timing.frame.width+32)
        timing.frame = NSRect(x: (window.frame.width-width)/2, y: 3, width: width, height: 22)
    }

    func webView(_ page: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let initial = action.targetFrame?.isMainFrame == true && action.navigationType == .other
            && action.request.url?.absoluteString == "about:blank"
        decisionHandler(initial ? .allow : .cancel)
    }

    func webView(_ page: WKWebView, didFinish navigation: WKNavigation!) {
        guard web === page, !presented else { return }
        // Only this fixed host-side probe runs. Reject clipped or empty answers.
        let motion = slowPreview ? (duration: 420, stagger: 95, limit: 18)
                                 : (duration: 125, stagger: 21, limit: 5)
        let probe = """
        (()=>{const b=document.body;
        if (!b.innerText.trim() || b.scrollWidth>innerWidth+2 || b.scrollHeight>innerHeight+2) return false;
        // The answer and all text remain readable immediately. Only decorative shapes enter in sequence.
        if (!matchMedia('(prefers-reduced-motion: reduce)').matches) {
          const shapes=b.querySelectorAll('svg :is(path,circle,ellipse,rect,line,polyline,polygon)');
          Array.from(shapes).slice(0,24).forEach((node,i) => {
            if (!node.closest('defs') && node.animate)
              node.animate([{opacity:0},{}],{duration:\(motion.duration),
                delay:Math.min(i,\(motion.limit))*\(motion.stagger),fill:'backwards'});
          });
        }
        return true})()
        """
        page.evaluateJavaScript(probe) { [weak self, weak page] value, _ in
            guard let self, let page, self.web === page else { return }
            guard value as? Bool == true else { self.fail(page); return }
            self.phases.append(String(format: "WebKit 排版 %.1f ms", self.now - self.started))
            self.scaffold?.removeFromSuperview()
            self.scaffold = nil
            self.headline = nil
            self.plain = ""
            page.isHidden = false
            self.presented = true
            self.updateStrip("正在采样首帧…")
            self.window.orderFrontRegardless()
            // Collect timings after presentation. A diagnostic failure must never
            // hide a valid answer or affect its lifetime.
            let token = self.generation
            DispatchQueue.main.asyncAfter(deadline: .now()+6) { [weak self] in
                if self?.generation == token { self?.timing.isHidden = true }
            }
            if self.duration > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now()+Double(self.duration)) { [weak self] in
                    if self?.generation == token { self?.dismiss() }
                }
            }
            let draw = self.now
            // Ask WebKit for a composited frame of our own markup, not a screen capture.
            let snapshot = WKSnapshotConfiguration()
            snapshot.snapshotWidth = 96
            page.takeSnapshot(with: snapshot) { [weak self, weak page] image, _ in
                guard let self, let page, self.web === page else { return }
                self.phases.append(image == nil ? "首帧未采样" : String(format: "首帧采样 %.1f ms", self.now-draw))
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
