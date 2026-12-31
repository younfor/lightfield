import AppKit
import Foundation
import QuartzCore

// Interactive or click-through, screenshot-invisible full-screen canvas for dynamic visual guides,
// animated hand-drawn sketches, arrows, spotlights, badges, voice-resizable callouts, freehand
// desktop ink drawing, and non-passthrough hover-intercepted single-item click-to-erase
// (mirroring Skydive's DesktopDrawingOverlay + DrawingRemovalContent).
final class InteractiveCanvasView: NSView {
    var onMouseDown: ((NSPoint) -> Void)?
    var onMouseDragged: ((NSPoint) -> Void)?
    var onMouseUp: ((NSPoint) -> Void)?

    override func mouseDown(with event: NSEvent) {
        onMouseDown?(convert(event.locationInWindow, from: nil))
    }
    override func mouseDragged(with event: NSEvent) {
        onMouseDragged?(convert(event.locationInWindow, from: nil))
    }
    override func mouseUp(with event: NSEvent) {
        onMouseUp?(convert(event.locationInWindow, from: nil))
    }
}

final class AnnotationOverlay: NSObject {
    enum InteractionMode: String {
        case passthrough
        case draw
        case erase
    }
    let window: NSPanel
    var present: (NSPanel) -> Void = { $0.orderFrontRegardless() }
    var onStateChange: (() -> Void)?
    var onInkChanged: (([[String: Any]]) -> Void)?
    /// Fires when user finishes a freehand stroke in `.draw` mode so the bar can seamlessly
    /// show an ink badge and focus the composer for "circle-and-ask".
    var onStrokeCommitted: ((Int) -> Void)?
    private(set) var currentFontSize: CGFloat = 20
    private(set) var currentColor: String = "cyan"
    private(set) var currentPosition: String = "auto"
    private(set) var isSticky: Bool = false
    private(set) var currentDuration: Double = 12.0
    private(set) var items: [[String: Any]] = []
    private(set) var itemHitRects: [String: CGRect] = [:]
    private(set) var itemCloseRects: [String: CGRect] = [:]
    private(set) var interactionMode: InteractionMode = .passthrough
    private(set) var isVisible: Bool = false
    /// True when the cursor is hovering directly over an annotation's erase badge in `.passthrough`
    /// mode — we temporarily disable `ignoresMouseEvents` ONLY for that tiny hit zone so clicking
    /// to erase an annotation NEVER leaks through to click an underlying button!
    private(set) var hoveringEraseTargetId: String?
    private var nextAutoId: Int = 1
    private var activeStrokePts: [CGPoint] = []
    private var activeStrokeLayer: CAShapeLayer?
    private let countdown = DismissCountdown()
    var countdownText: String { countdown.visibleText }
    func updateCard(question: String, answer: String) {
        guard let index = items.indices.last, items[index]["type"] as? String == "callout" else { return }
        items[index]["title"] = String(question.prefix(48))
        items[index]["text"] = answer
        isSticky = true
        render(animate: false)
    }

    func holdForConversation() { countdown.cancel() }
    private var sequence: Int = 0

    override init() {
        let frame = NSScreen.screens.first?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        super.init()
        window.title = "SkyDive · 画布标注"
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = true
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        window.sharingType = .none
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
    }

    func setInteractionMode(_ mode: InteractionMode) {
        interactionMode = mode
        hoveringEraseTargetId = nil
        window.ignoresMouseEvents = (mode == .passthrough)
        if mode != .passthrough {
            isSticky = true
            countdown.cancel()
            render(animate: false)
        } else if items.isEmpty {
            clear(animated: false)
        } else {
            render(animate: false)
        }
        onStateChange?()
    }

    /// Update hover-intercept state from global mouse motion in `.passthrough` mode:
    /// when the pointer enters an annotation's corner `×` badge, temporarily capture mouse events
    /// so clicking `×` cleanly consumes the click without clicking whatever app button sits behind it.
    @discardableResult
    func updateHover(screenPoint: NSPoint) -> String? {
        guard isVisible, interactionMode == .passthrough, !items.isEmpty else {
            if hoveringEraseTargetId != nil {
                hoveringEraseTargetId = nil
                window.ignoresMouseEvents = true
            }
            return nil
        }
        let frame = window.frame
        guard frame.contains(screenPoint) else {
            if hoveringEraseTargetId != nil {
                hoveringEraseTargetId = nil
                window.ignoresMouseEvents = true
            }
            return nil
        }
        let local = NSPoint(x: screenPoint.x - frame.origin.x, y: screenPoint.y - frame.origin.y)
        var hitId: String? = nil
        for item in items.reversed() {
            guard let id = item["id"] as? String, let badgeRect = itemCloseRects[id] else { continue }
            if badgeRect.insetBy(dx: -4, dy: -4).contains(local) {
                hitId = id
                break
            }
        }
        if hitId != hoveringEraseTargetId {
            hoveringEraseTargetId = hitId
            window.ignoresMouseEvents = (hitId == nil)
        }
        return hitId
    }

    private func ensureIds(_ list: [[String: Any]]) -> [[String: Any]] {
        list.map { raw in
            var item = raw
            if let existing = item["id"] as? String, !existing.isEmpty {
                return item
            }
            item["id"] = "ann-\(nextAutoId)"
            nextAutoId += 1
            return item
        }
    }

    func userInkAnnotations() -> [[String: Any]] {
        items.compactMap { item in
            guard let id = item["id"] as? String, id.hasPrefix("ink-"),
                  let pts = item["points"] as? [[Int]], pts.count >= 2 else { return nil }
            let xs = pts.compactMap { $0.count == 2 ? $0[0] : nil }
            let ys = pts.compactMap { $0.count == 2 ? $0[1] : nil }
            guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return nil }
            return [
                "id": id,
                "bbox": [x0, y0, x1, y1],
                "center": [(x0 + x1) / 2, (y0 + y1) / 2],
                "points": pts,
                "color": (item["color"] as? String) ?? currentColor,
            ]
        }
    }

    private func notifyInkChanged() {
        onInkChanged?(userInkAnnotations())
    }

    /// Click-erase helper for explicit erase badge or `.erase` mode (returns erased item ID).
    @discardableResult
    func eraseAtScreenPoint(_ screenPoint: NSPoint) -> String? {
        guard isVisible, !items.isEmpty else { return nil }
        let frame = window.frame
        guard frame.contains(screenPoint) else { return nil }
        let local = NSPoint(x: screenPoint.x - frame.origin.x, y: screenPoint.y - frame.origin.y)
        return removeItem(at: local)
    }

    @discardableResult
    func removeItem(id: String) -> Bool {
        let before = items.count
        items.removeAll { ($0["id"] as? String) == id }
        guard items.count != before else { return false }
        hoveringEraseTargetId = nil
        if items.isEmpty && interactionMode == .passthrough {
            clear(animated: false)
        } else {
            render(animate: false)
            notifyInkChanged()
        }
        onStateChange?()
        return true
    }

    @discardableResult
    func removeItem(at point: CGPoint) -> String? {
        // First prioritize clicking any corner `×` badge directly.
        for item in items.reversed() {
            guard let id = item["id"] as? String, let badgeRect = itemCloseRects[id] else { continue }
            if badgeRect.insetBy(dx: -4, dy: -4).contains(point) {
                removeItem(id: id)
                return id
            }
        }
        // Fallback: hit full annotation bounds (used in explicit `.erase` mode or direct API).
        for item in items.reversed() {
            guard let id = item["id"] as? String, let hit = itemHitRects[id] else { continue }
            if hit.insetBy(dx: -16, dy: -16).contains(point) {
                removeItem(id: id)
                return id
            }
        }
        return nil
    }

    func addFreehandStroke(points: [CGPoint], in frame: NSRect? = nil, autoFocusComposer: Bool = false) {
        let f = frame ?? screenFrame()
        guard points.count >= 2, f.width > 1, f.height > 1 else { return }
        let normPts: [[Int]] = points.map { p in
            let nx = max(0, min(999, Int(round(p.x / f.width * 1000.0))))
            let ny = max(0, min(999, Int(round((1.0 - p.y / f.height) * 1000.0))))
            return [nx, ny]
        }
        let strokeItem: [String: Any] = [
            "id": "ink-\(nextAutoId)",
            "type": "stroke",
            "points": normPts,
            "color": currentColor,
            "lineWidth": 4.5,
        ]
        nextAutoId += 1
        items.append(strokeItem)
        isSticky = true
        if autoFocusComposer {
            interactionMode = .passthrough
        }
        render(animate: false)
        let inkCount = userInkAnnotations().count
        notifyInkChanged()
        onStateChange?()
        if autoFocusComposer {
            onStrokeCommitted?(inkCount)
        }
    }

    static func color(named raw: String?) -> NSColor {
        let key = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch key {
        case "red", "红", "红色": return NSColor(srgbRed: 1.0, green: 0.30, blue: 0.31, alpha: 1)
        case "orange", "橙", "橙色": return NSColor(srgbRed: 0.98, green: 0.57, blue: 0.24, alpha: 1)
        case "yellow", "黄", "黄色": return NSColor(srgbRed: 0.98, green: 0.80, blue: 0.08, alpha: 1)
        case "green", "绿", "绿色": return NSColor(srgbRed: 0.20, green: 0.83, blue: 0.60, alpha: 1)
        case "blue", "蓝", "蓝色": return NSColor(srgbRed: 0.23, green: 0.51, blue: 0.96, alpha: 1)
        case "purple", "紫", "紫色": return NSColor(srgbRed: 0.65, green: 0.55, blue: 0.98, alpha: 1)
        case "pink", "粉", "粉色": return NSColor(srgbRed: 0.96, green: 0.45, blue: 0.71, alpha: 1)
        case "white", "白", "白色": return NSColor(srgbRed: 0.97, green: 0.98, blue: 0.99, alpha: 1)
        case "cyan", "青", "青色", "": return NSColor(srgbRed: 0.13, green: 0.83, blue: 0.93, alpha: 1)
        default:
            if key.hasPrefix("#"), key.count == 7, let hex = UInt32(key.dropFirst(), radix: 16) {
                return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
                               green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                               blue: CGFloat(hex & 0xFF) / 255.0, alpha: 1)
            }
            return NSColor(srgbRed: 0.13, green: 0.83, blue: 0.93, alpha: 1)
        }
    }

    private func screenFrame() -> NSRect {
        NSScreen.screens.first?.frame ?? activeDisplayScreen()?.frame ?? window.frame
    }

    private func pt(_ xy: [Double], in frame: NSRect) -> CGPoint {
        let nx = max(0.0, min(999.0, xy[0])) / 1000.0
        let ny = max(0.0, min(999.0, xy[1])) / 1000.0
        return CGPoint(x: frame.width * CGFloat(nx), y: frame.height * CGFloat(1.0 - ny))
    }

    private func numPair(_ raw: Any?) -> [Double]? {
        guard let arr = raw as? [Any], arr.count == 2 else { return nil }
        guard let a = (arr[0] as? NSNumber)?.doubleValue,
              let b = (arr[1] as? NSNumber)?.doubleValue else { return nil }
        return [a, b]
    }

    private func numQuad(_ raw: Any?) -> [Double]? {
        guard let arr = raw as? [Any], arr.count == 4 else { return nil }
        let vals = arr.compactMap { ($0 as? NSNumber)?.doubleValue }
        return vals.count == 4 ? vals : nil
    }

    private func rectFrom(_ raw: [Double], in frame: NSRect) -> CGRect {
        let p0 = pt([raw[0], raw[1]], in: frame)
        let p1 = pt([raw[2], raw[3]], in: frame)
        return CGRect(x: min(p0.x, p1.x), y: min(p0.y, p1.y),
                      width: max(8, abs(p1.x - p0.x)), height: max(8, abs(p1.y - p0.y)))
    }

    func clear(animated: Bool = true) {
        sequence += 1
        countdown.cancel()
        items = []
        itemHitRects = [:]
        itemCloseRects = [:]
        hoveringEraseTargetId = nil
        activeStrokePts = []
        activeStrokeLayer = nil
        interactionMode = .passthrough
        window.ignoresMouseEvents = true
        isVisible = false
        notifyInkChanged()
        onStateChange?()
        if !animated {
            window.orderOut(nil)
            window.contentView = nil
            return
        }
        let token = sequence
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.24
            self.window.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            guard let self, self.sequence == token else { return }
            self.window.orderOut(nil)
            self.window.contentView = nil
        }
    }

    func handle(_ payload: [String: Any], captions: Captions? = nil) {
        let action = (payload["action"] as? String ?? "draw").lowercased()
        if action == "clear" {
            clear(animated: payload["animated"] as? Bool ?? true)
            return
        }
        if action == "remove" {
            if let id = payload["id"] as? String, !id.isEmpty {
                removeItem(id: id)
            } else if let p = numPair(payload["xy"]) {
                removeItem(at: pt(p, in: screenFrame()))
            }
            return
        }
        if action == "mode" {
            let m = (payload["mode"] as? String ?? "passthrough").lowercased()
            setInteractionMode(InteractionMode(rawValue: m) ?? .passthrough)
            return
        }
        let style = payload["style"] as? [String: Any] ?? payload
        var styleChanged = false
        if let fs = (style["fontSize"] as? NSNumber)?.doubleValue {
            currentFontSize = max(12, min(48, CGFloat(fs)))
            styleChanged = true
        } else if let delta = (style["deltaFont"] as? NSNumber)?.doubleValue {
            currentFontSize = max(12, min(48, currentFontSize + CGFloat(delta)))
            styleChanged = true
        }
        if let c = style["color"] as? String, !c.isEmpty {
            currentColor = c
            styleChanged = true
        }
        if let pos = style["position"] as? String, !pos.isEmpty {
            currentPosition = pos
            styleChanged = true
        }
        if let st = (payload["sticky"] as? Bool) ?? (style["sticky"] as? Bool) {
            isSticky = st
            styleChanged = true
        }
        if let dur = ((payload["duration"] as? NSNumber) ?? (style["duration"] as? NSNumber))?.doubleValue {
            currentDuration = max(0, dur)
            styleChanged = true
        }
        if styleChanged, let cap = captions {
            let capDur: Int? = isSticky ? 0 : (currentDuration > 0 ? Int(round(currentDuration)) : nil)
            let syncCaption = (payload["syncCaptions"] as? Bool) ?? (action == "style")
            if syncCaption {
                cap.applyStyle(fontSize: currentFontSize, duration: capDur,
                               replay: action == "style" && items.isEmpty)
            }
        }
        if action == "style" {
            if !items.isEmpty {
                let resizeFont = style["fontSize"] != nil || style["deltaFont"] != nil
                let recolor = (style["color"] as? String)?.isEmpty == false
                let reposition = (style["position"] as? String)?.isEmpty == false
                items = items.map { item in
                    var updated = item
                    if resizeFont { updated["fontSize"] = Double(currentFontSize) }
                    if recolor { updated["color"] = currentColor }
                    if reposition { updated["position"] = currentPosition }
                    return updated
                }
                render(animate: false)
            }
            return
        }
        let incoming = ensureIds(payload["items"] as? [[String: Any]] ?? [])
        let replace = payload["replace"] as? Bool ?? true
        items = replace ? incoming : (items + incoming)
        if items.isEmpty && interactionMode == .passthrough {
            clear(animated: false)
            return
        }
        render(animate: payload["animate"] as? Bool ?? true)
        onStateChange?()
    }

    private func addCloseBadge(for itemId: String, near rect: CGRect, in canvas: NSView, bounds: CGSize) {
        let dia: CGFloat = 18
        let bx = max(8, min(rect.maxX - dia * 0.35, bounds.width - dia - 8))
        let by = max(8, min(rect.maxY - dia * 0.35, bounds.height - dia - 8))
        let badgeFrame = NSRect(x: round(bx), y: round(by), width: dia, height: dia)
        let chip = NSView(frame: badgeFrame)
        chip.wantsLayer = true
        chip.layer?.backgroundColor = NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 0.86).cgColor
        chip.layer?.cornerRadius = dia / 2
        chip.layer?.borderWidth = 1.0
        chip.layer?.borderColor = NSColor.white.withAlphaComponent(0.32).cgColor
        let xLabel = NSTextField(labelWithString: "×")
        xLabel.font = .systemFont(ofSize: 12, weight: .bold)
        xLabel.textColor = NSColor.white.withAlphaComponent(0.9)
        xLabel.alignment = .center
        xLabel.frame = NSRect(x: 0, y: 1, width: dia, height: dia - 2)
        chip.addSubview(xLabel)
        canvas.addSubview(chip)
        itemCloseRects[itemId] = badgeFrame
    }

    private func render(animate: Bool) {
        sequence += 1
        countdown.cancel()
        itemHitRects = [:]
        itemCloseRects = [:]
        hoveringEraseTargetId = nil
        activeStrokePts = []
        activeStrokeLayer = nil
        let frame = screenFrame()
        window.setFrame(frame, display: false)
        window.ignoresMouseEvents = (interactionMode == .passthrough)
        let canvas = InteractiveCanvasView(frame: NSRect(origin: .zero, size: frame.size))
        canvas.wantsLayer = true
        guard let root = canvas.layer else { return }
        let scale = window.screen?.backingScaleFactor ?? NSScreen.screens.first?.backingScaleFactor ?? 2.0
        root.contentsScale = scale
        if interactionMode != .passthrough {
            root.backgroundColor = NSColor.black.withAlphaComponent(0.02).cgColor
            let hint = interactionMode == .draw
                ? "✏️ 自由圈选 · 画完松手自动聚焦提问 · Esc 退出"
                : "🧽 点擦标注 · 点击任意单条标注即可擦除 · Esc 退出"
            addPillTag(text: hint, at: CGPoint(x: round(frame.width / 2 - 195), y: frame.height - 86),
                       accent: interactionMode == .draw ? .systemCyan : .systemOrange,
                       fontSize: 13.5, in: canvas, bounds: frame.size)
        }
        canvas.onMouseDown = { [weak self] p in
            guard let self else { return }
            if self.interactionMode == .passthrough {
                // Non-leaking intercept: only triggered when cursor hovered over a corner `×` badge!
                if self.removeItem(at: p) == nil {
                    self.hoveringEraseTargetId = nil
                    self.window.ignoresMouseEvents = true
                }
                return
            }
            if self.interactionMode == .erase {
                self.removeItem(at: p)
            } else if self.interactionMode == .draw {
                self.activeStrokePts = [p]
                let sl = CAShapeLayer()
                sl.contentsScale = scale
                sl.allowsEdgeAntialiasing = true
                sl.fillColor = nil
                sl.strokeColor = Self.color(named: self.currentColor).cgColor
                sl.lineWidth = 4.5
                sl.lineCap = .round
                sl.lineJoin = .round
                root.addSublayer(sl)
                self.activeStrokeLayer = sl
            }
        }
        canvas.onMouseDragged = { [weak self] p in
            guard let self, self.interactionMode == .draw, let sl = self.activeStrokeLayer else { return }
            if let last = self.activeStrokePts.last, hypot(p.x - last.x, p.y - last.y) < 3.0 { return }
            self.activeStrokePts.append(p)
            let path = CGMutablePath()
            if let first = self.activeStrokePts.first {
                path.move(to: first)
                for pt in self.activeStrokePts.dropFirst() { path.addLine(to: pt) }
            }
            sl.path = path
        }
        canvas.onMouseUp = { [weak self] p in
            guard let self, self.interactionMode == .draw else { return }
            if self.activeStrokePts.count == 1 {
                self.activeStrokePts.append(CGPoint(x: p.x + 2, y: p.y + 2))
            }
            let pts = self.activeStrokePts
            self.activeStrokePts = []
            self.activeStrokeLayer = nil
            if pts.count >= 2 {
                self.addFreehandStroke(points: pts, in: frame, autoFocusComposer: true)
            }
        }
        func configureShape(_ s: CAShapeLayer) {
            s.contentsScale = scale
            s.allowsEdgeAntialiasing = true
        }

        for (idx, item) in items.enumerated() {
            let itemId = (item["id"] as? String) ?? "ann-idx-\(idx)"
            let type = (item["type"] as? String ?? "circle").lowercased()
            let accent = Self.color(named: (item["color"] as? String) ?? currentColor)
            let itemFont = CGFloat((item["fontSize"] as? NSNumber)?.doubleValue ?? Double(currentFontSize))
            let lineWidth = max(2.0, CGFloat((item["lineWidth"] as? NSNumber)?.doubleValue ?? 4.0))
            let labelText = (item["text"] as? String ?? item["label"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            switch type {
            case "spotlight":
                let hole: CGRect
                if let q = numQuad(item["rect"]) {
                    hole = rectFrom(q, in: frame).insetBy(dx: -8, dy: -8)
                } else if let p = numPair(item["xy"]) {
                    let c = pt(p, in: frame)
                    let r = CGFloat((item["radius"] as? NSNumber)?.doubleValue ?? 64)
                    hole = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                } else { continue }
                let maskPath = CGMutablePath()
                maskPath.addRect(CGRect(origin: .zero, size: frame.size))
                maskPath.addRoundedRect(in: hole, cornerWidth: 14, cornerHeight: 14)
                let scrim = CAShapeLayer()
                configureShape(scrim)
                scrim.path = maskPath
                scrim.fillRule = .evenOdd
                scrim.fillColor = NSColor.black.withAlphaComponent(0.42).cgColor
                root.addSublayer(scrim)

                let border = CAShapeLayer()
                configureShape(border)
                border.path = CGPath(roundedRect: hole, cornerWidth: 14, cornerHeight: 14, transform: nil)
                border.fillColor = nil
                border.strokeColor = accent.cgColor
                border.lineWidth = lineWidth
                border.shadowColor = accent.cgColor
                border.shadowRadius = 10
                border.shadowOpacity = 0.85
                border.shadowOffset = .zero
                root.addSublayer(border)
                itemHitRects[itemId] = hole
                addCloseBadge(for: itemId, near: hole, in: canvas, bounds: frame.size)
                if animate { addStrokeAnimation(to: border, duration: 0.42) }
                if !labelText.isEmpty {
                    addCallout(text: labelText, title: item["title"] as? String, near: CGPoint(x: hole.midX, y: hole.maxY + 14),
                               position: (item["position"] as? String) ?? currentPosition, accent: accent,
                               fontSize: itemFont, in: canvas, bounds: frame.size, animate: animate)
                }

            case "box":
                let rect: CGRect
                if let q = numQuad(item["rect"]) {
                    rect = rectFrom(q, in: frame)
                } else if let p = numPair(item["xy"]) {
                    let c = pt(p, in: frame)
                    let w = CGFloat((item["w"] as? NSNumber)?.doubleValue ?? 140)
                    let h = CGFloat((item["h"] as? NSNumber)?.doubleValue ?? 48)
                    rect = CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
                } else { continue }
                let boxLayer = CAShapeLayer()
                configureShape(boxLayer)
                boxLayer.path = CGPath(roundedRect: rect, cornerWidth: 10, cornerHeight: 10, transform: nil)
                boxLayer.fillColor = accent.withAlphaComponent(0.14).cgColor
                boxLayer.strokeColor = accent.cgColor
                boxLayer.lineWidth = lineWidth
                boxLayer.shadowColor = accent.cgColor
                boxLayer.shadowRadius = 8
                boxLayer.shadowOpacity = 0.7
                boxLayer.shadowOffset = .zero
                root.addSublayer(boxLayer)
                itemHitRects[itemId] = rect
                addCloseBadge(for: itemId, near: rect, in: canvas, bounds: frame.size)
                if animate {
                    addStrokeAnimation(to: boxLayer, duration: 0.36)
                    addPulseAnimation(to: boxLayer)
                }
                if !labelText.isEmpty {
                    addPillTag(text: labelText, at: CGPoint(x: rect.minX, y: rect.maxY + 6),
                               accent: accent, fontSize: max(13, itemFont * 0.8), in: canvas, bounds: frame.size)
                }

            case "circle":
                guard let p = numPair(item["xy"]) else { continue }
                let c = pt(p, in: frame)
                let r = max(14, CGFloat((item["radius"] as? NSNumber)?.doubleValue ?? 28))
                let boundsRect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                let ring = CAShapeLayer()
                configureShape(ring)
                ring.path = CGPath(ellipseIn: boundsRect, transform: nil)
                ring.fillColor = accent.withAlphaComponent(0.16).cgColor
                ring.strokeColor = accent.cgColor
                ring.lineWidth = lineWidth
                ring.shadowColor = accent.cgColor
                ring.shadowRadius = 9
                ring.shadowOpacity = 0.85
                ring.shadowOffset = .zero
                root.addSublayer(ring)
                itemHitRects[itemId] = boundsRect
                addCloseBadge(for: itemId, near: boundsRect, in: canvas, bounds: frame.size)
                if animate { addPulseAnimation(to: ring) }
                if !labelText.isEmpty {
                    addPillTag(text: labelText, at: CGPoint(x: c.x - 20, y: c.y + r + 8),
                               accent: accent, fontSize: max(13, itemFont * 0.82), in: canvas, bounds: frame.size)
                }

            case "sketch_circle":
                let rx: CGFloat, ry: CGFloat, cx: CGFloat, cy: CGFloat
                if let q = numQuad(item["rect"]) {
                    let r = rectFrom(q, in: frame)
                    cx = r.midX; cy = r.midY
                    rx = max(24, r.width * 0.62); ry = max(18, r.height * 0.68)
                } else if let p = numPair(item["xy"]) {
                    let c = pt(p, in: frame)
                    let rad = max(20, CGFloat((item["radius"] as? NSNumber)?.doubleValue ?? 36))
                    cx = c.x; cy = c.y
                    rx = CGFloat((item["rx"] as? NSNumber)?.doubleValue ?? Double(rad * 1.25))
                    ry = CGFloat((item["ry"] as? NSNumber)?.doubleValue ?? Double(rad * 0.92))
                } else { continue }
                let sketch = CAShapeLayer()
                configureShape(sketch)
                sketch.path = makeSketchOvalPath(cx: cx, cy: cy, rx: rx, ry: ry, seed: idx + 1)
                sketch.fillColor = nil
                sketch.strokeColor = accent.cgColor
                sketch.lineWidth = lineWidth + 0.8
                sketch.lineCap = .round
                sketch.lineJoin = .round
                sketch.shadowColor = accent.cgColor
                sketch.shadowRadius = 6
                sketch.shadowOpacity = 0.75
                sketch.shadowOffset = .zero
                root.addSublayer(sketch)
                let rect = CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2)
                itemHitRects[itemId] = rect
                addCloseBadge(for: itemId, near: rect, in: canvas, bounds: frame.size)
                if animate { addStrokeAnimation(to: sketch, duration: 0.55) }
                if !labelText.isEmpty {
                    addPillTag(text: labelText, at: CGPoint(x: cx - rx * 0.4, y: cy + ry + 10),
                               accent: accent, fontSize: max(14, itemFont * 0.85), in: canvas, bounds: frame.size)
                }

            case "underline":
                let p0: CGPoint, p1: CGPoint
                if let q = numQuad(item["rect"]) {
                    let r = rectFrom(q, in: frame)
                    p0 = CGPoint(x: r.minX - 4, y: r.minY - 5)
                    p1 = CGPoint(x: r.maxX + 4, y: r.minY - 5)
                } else if let f = numPair(item["from"]), let t = numPair(item["to"]) {
                    p0 = pt(f, in: frame); p1 = pt(t, in: frame)
                } else if let p = numPair(item["xy"]) {
                    let c = pt(p, in: frame)
                    let w = CGFloat((item["w"] as? NSNumber)?.doubleValue ?? 120)
                    p0 = CGPoint(x: c.x - w / 2, y: c.y - 16)
                    p1 = CGPoint(x: c.x + w / 2, y: c.y - 16)
                } else { continue }
                let ul = CAShapeLayer()
                configureShape(ul)
                let path = CGMutablePath()
                let mid = CGPoint(x: (p0.x + p1.x) / 2, y: (p0.y + p1.y) / 2 - 4)
                path.move(to: p0)
                path.addQuadCurve(to: p1, control: mid)
                ul.path = path
                ul.fillColor = nil
                ul.strokeColor = accent.cgColor
                ul.lineWidth = lineWidth + 1.0
                ul.lineCap = .round
                ul.shadowColor = accent.cgColor
                ul.shadowRadius = 5
                ul.shadowOpacity = 0.7
                ul.shadowOffset = .zero
                root.addSublayer(ul)
                let rect = CGRect(x: min(p0.x, p1.x), y: min(p0.y, p1.y) - 8,
                                  width: max(12, abs(p1.x - p0.x)), height: max(16, abs(p1.y - p0.y) + 16))
                itemHitRects[itemId] = rect
                addCloseBadge(for: itemId, near: rect, in: canvas, bounds: frame.size)
                if animate { addStrokeAnimation(to: ul, duration: 0.38) }

            case "stroke":
                guard let rawPts = item["points"] as? [Any] else { continue }
                let pts = rawPts.compactMap { numPair($0) }.map { pt($0, in: frame) }
                guard pts.count >= 2 else { continue }
                let path = CGMutablePath()
                path.move(to: pts[0])
                if pts.count == 2 {
                    path.addLine(to: pts[1])
                } else {
                    for i in 1..<(pts.count - 1) {
                        let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
                        path.addQuadCurve(to: mid, control: pts[i])
                    }
                    path.addLine(to: pts.last!)
                }
                let strokeLayer = CAShapeLayer()
                configureShape(strokeLayer)
                strokeLayer.path = path
                strokeLayer.fillColor = nil
                strokeLayer.strokeColor = accent.cgColor
                strokeLayer.lineWidth = lineWidth + 0.5
                strokeLayer.lineCap = .round
                strokeLayer.lineJoin = .round
                strokeLayer.shadowColor = accent.cgColor
                strokeLayer.shadowRadius = 5
                strokeLayer.shadowOpacity = 0.7
                strokeLayer.shadowOffset = .zero
                root.addSublayer(strokeLayer)
                let rect = path.boundingBoxOfPath
                itemHitRects[itemId] = rect
                addCloseBadge(for: itemId, near: rect, in: canvas, bounds: frame.size)
                if animate { addStrokeAnimation(to: strokeLayer, duration: 0.60) }

            case "arrow":
                guard let f = numPair(item["from"]), let t = numPair(item["to"]) else { continue }
                let start = pt(f, in: frame)
                let end = pt(t, in: frame)
                let dx = end.x - start.x, dy = end.y - start.y
                let dist = max(1, hypot(dx, dy))
                let bend = min(46, dist * 0.16)
                let ctrl = CGPoint(x: (start.x + end.x) / 2 - dy / dist * bend,
                                   y: (start.y + end.y) / 2 + dx / dist * bend)
                let shaft = CGMutablePath()
                shaft.move(to: start)
                shaft.addQuadCurve(to: end, control: ctrl)
                let tx = end.x - ctrl.x, ty = end.y - ctrl.y
                let angle = atan2(ty, tx)
                let headLen = max(14, lineWidth * 3.8)
                let spread: CGFloat = .pi / 6.5
                let leftTip = CGPoint(x: end.x - headLen * cos(angle - spread),
                                      y: end.y - headLen * sin(angle - spread))
                let rightTip = CGPoint(x: end.x - headLen * cos(angle + spread),
                                       y: end.y - headLen * sin(angle + spread))
                shaft.move(to: leftTip)
                shaft.addLine(to: end)
                shaft.addLine(to: rightTip)

                let arrowLayer = CAShapeLayer()
                configureShape(arrowLayer)
                arrowLayer.path = shaft
                arrowLayer.fillColor = nil
                arrowLayer.strokeColor = accent.cgColor
                arrowLayer.lineWidth = lineWidth
                arrowLayer.lineCap = .round
                arrowLayer.lineJoin = .round
                arrowLayer.shadowColor = accent.cgColor
                arrowLayer.shadowRadius = 7
                arrowLayer.shadowOpacity = 0.8
                arrowLayer.shadowOffset = .zero
                root.addSublayer(arrowLayer)
                let rect = shaft.boundingBoxOfPath
                itemHitRects[itemId] = rect
                addCloseBadge(for: itemId, near: rect, in: canvas, bounds: frame.size)
                if animate { addStrokeAnimation(to: arrowLayer, duration: 0.44) }
                if !labelText.isEmpty {
                    addPillTag(text: labelText, at: CGPoint(x: start.x - 16, y: start.y + 8),
                               accent: accent, fontSize: max(14, itemFont * 0.85), in: canvas, bounds: frame.size)
                }

            case "badge":
                guard let p = numPair(item["xy"]) else { continue }
                let c = pt(p, in: frame)
                let stepStr: String
                if let n = (item["step"] as? NSNumber)?.intValue { stepStr = "\(n)" }
                else if let s = item["step"] as? String, !s.isEmpty { stepStr = s }
                else { stepStr = "\(idx + 1)" }
                let dia = max(28, ceil(itemFont * 1.45))
                let badge = NSView(frame: NSRect(x: c.x - dia / 2, y: c.y - dia / 2, width: dia, height: dia))
                badge.wantsLayer = true
                badge.layer?.backgroundColor = accent.cgColor
                badge.layer?.cornerRadius = dia / 2
                badge.layer?.borderWidth = 2
                badge.layer?.borderColor = NSColor.white.cgColor
                badge.layer?.shadowColor = NSColor.black.cgColor
                badge.layer?.shadowOpacity = 0.45
                badge.layer?.shadowRadius = 6
                badge.layer?.shadowOffset = CGSize(width: 0, height: -2)
                let numField = NSTextField(labelWithString: stepStr)
                numField.font = NSFont.systemFont(ofSize: max(14, round(itemFont * 0.85)), weight: .bold)
                numField.textColor = Self.contrastInk(for: accent)
                numField.sizeToFit()
                numField.setFrameOrigin(NSPoint(x: round((dia - numField.frame.width) / 2),
                                                y: round((dia - numField.frame.height) / 2)))
                badge.addSubview(numField)
                canvas.addSubview(badge)
                itemHitRects[itemId] = badge.frame
                addCloseBadge(for: itemId, near: badge.frame, in: canvas, bounds: frame.size)
                if animate, let bl = badge.layer { addPopAnimation(to: bl) }
                if !labelText.isEmpty {
                    addPillTag(text: labelText, at: CGPoint(x: badge.frame.maxX + 8, y: c.y - dia * 0.45),
                               accent: accent, fontSize: max(14, itemFont * 0.85), in: canvas, bounds: frame.size)
                }

            case "callout", "label":
                guard !labelText.isEmpty else { continue }
                let anchorPt: CGPoint?
                if let p = numPair(item["xy"]) { anchorPt = pt(p, in: frame) }
                else { anchorPt = nil }
                let cardFrame = addCallout(text: labelText, title: item["title"] as? String, near: anchorPt,
                           position: (item["position"] as? String) ?? currentPosition, accent: accent,
                           fontSize: itemFont, in: canvas, bounds: frame.size, animate: animate)
                if !isSticky && currentDuration > 0 {
                    countdown.addBadge(below: cardFrame, in: canvas)
                }
                itemHitRects[itemId] = cardFrame
                addCloseBadge(for: itemId, near: cardFrame, in: canvas, bounds: frame.size)

            default:
                continue
            }
        }

        window.contentView = canvas
        window.alphaValue = 1
        isVisible = true
        present(window)

        let token = sequence
        if !isSticky && currentDuration > 0 {
            countdown.start(seconds: currentDuration) { [weak self] in
                guard let self, self.sequence == token else { return }
                self.clear(animated: true)
            }
        }
    }

    private static func contrastInk(for bg: NSColor) -> NSColor {
        let rgb = bg.usingColorSpace(.sRGB) ?? bg
        let lum = 0.299 * rgb.redComponent + 0.587 * rgb.greenComponent + 0.114 * rgb.blueComponent
        return lum > 0.62 ? .black : .white
    }

    private func makeSketchOvalPath(cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat, seed: Int) -> CGPath {
        let path = CGMutablePath()
        let steps = 44
        let totalAngle = CGFloat.pi * 2.16
        let startAngle: CGFloat = -CGFloat.pi * 0.35 + CGFloat(seed % 5) * 0.14
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let ang = startAngle + totalAngle * t
            let wobble = 1.0 + 0.045 * sin(ang * 3.0 + CGFloat(seed)) + 0.025 * cos(ang * 5.0 - CGFloat(seed))
            let spiral = 1.0 + 0.05 * (t - 0.5)
            let x = cx + rx * wobble * spiral * cos(ang)
            let y = cy + ry * wobble * spiral * sin(ang)
            if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        return path
    }

    private func addStrokeAnimation(to layer: CAShapeLayer, duration: CFTimeInterval) {
        let anim = CABasicAnimation(keyPath: "strokeEnd")
        anim.fromValue = 0.0
        anim.toValue = 1.0
        anim.duration = duration
        anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(anim, forKey: "drawOn")
    }

    private func addPulseAnimation(to layer: CALayer) {
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = 1.0
        anim.toValue = 0.58
        anim.duration = 0.95
        anim.autoreverses = true
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(anim, forKey: "pulse")
    }

    private func addPopAnimation(to layer: CALayer) {
        let anim = CABasicAnimation(keyPath: "transform.scale")
        anim.fromValue = 0.55
        anim.toValue = 1.0
        anim.duration = 0.24
        anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(anim, forKey: "pop")
    }

    private func addPillTag(text: String, at origin: CGPoint, accent: NSColor, fontSize: CGFloat,
                            in canvas: NSView, bounds: CGSize) {
        let font = NSFont.systemFont(ofSize: max(12, min(44, fontSize)), weight: .semibold)
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = Self.contrastInk(for: accent)
        label.sizeToFit()
        let padX: CGFloat = max(10, round(fontSize * 0.6))
        let padY: CGFloat = max(5, round(fontSize * 0.28))
        let w = min(bounds.width - 32, label.frame.width + padX * 2)
        let h = label.frame.height + padY * 2
        let x = max(16, min(origin.x, bounds.width - w - 16))
        let y = max(16, min(origin.y, bounds.height - h - 16))
        let pill = NSView(frame: NSRect(x: x, y: y, width: w, height: h))
        pill.wantsLayer = true
        pill.layer?.backgroundColor = accent.cgColor
        pill.layer?.cornerRadius = min(14, h / 2)
        pill.layer?.shadowColor = NSColor.black.cgColor
        pill.layer?.shadowOpacity = 0.38
        pill.layer?.shadowRadius = 6
        pill.layer?.shadowOffset = CGSize(width: 0, height: -2)
        label.frame = NSRect(x: padX, y: padY, width: w - padX * 2, height: label.frame.height)
        pill.addSubview(label)
        canvas.addSubview(pill)
    }

    @discardableResult
    private func addCallout(text: String, title: String?, near anchor: CGPoint?, position: String,
                            accent: NSColor, fontSize: CGFloat, in canvas: NSView, bounds: CGSize, animate: Bool) -> CGRect {
        let clampedFont = max(12, min(48, fontSize))
        let maxTextW = max(240, min(bounds.width * 0.52, round(clampedFont * 18.0)))
        let padX = max(16, round(clampedFont * 0.8))
        let padY = max(12, round(clampedFont * 0.6))

        let mdStyle = MarkdownRenderer.Style(
            baseFontSize: clampedFont,
            baseWeight: .medium,
            textColor: .white,
            accentColor: accent,
            hintColor: NSColor(white: 0.78, alpha: 1.0),
            codeBgColor: NSColor(white: 1.0, alpha: 0.12),
            lineSpacing: max(3.0, round(clampedFont * 0.22)),
            paragraphSpacing: max(3.0, round(clampedFont * 0.24))
        )
        let renderedBody = MarkdownRenderer.render(text, style: mdStyle)
        let body = NSTextField(wrappingLabelWithString: "")
        body.attributedStringValue = renderedBody
        let bodySize = body.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: maxTextW, height: 2000))

        var titleField: NSTextField? = nil
        var titleH: CGFloat = 0
        var contentW = bodySize.width
        if let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            let tf = NSTextField(labelWithString: t)
            tf.font = NSFont.systemFont(ofSize: max(12, round(clampedFont * 0.78)), weight: .bold)
            tf.textColor = accent
            tf.sizeToFit()
            titleField = tf
            titleH = tf.frame.height + 6
            contentW = max(contentW, min(maxTextW, tf.frame.width))
        }

        let cardW = ceil(contentW) + padX * 2 + 6
        let cardH = ceil(bodySize.height + titleH) + padY * 2
        let margin: CGFloat = 28
        let posKey = position.lowercased()
        let x: CGFloat
        let y: CGFloat
        switch posKey {
        case "top_right":
            x = bounds.width - cardW - margin; y = bounds.height - cardH - 64
        case "top_left":
            x = margin; y = bounds.height - cardH - 64
        case "bottom_right":
            x = bounds.width - cardW - margin; y = margin + 40
        case "bottom_left":
            x = margin; y = margin + 40
        case "top":
            x = (bounds.width - cardW) / 2; y = bounds.height - cardH - 64
        case "bottom":
            x = (bounds.width - cardW) / 2; y = margin + 40
        case "center":
            x = (bounds.width - cardW) / 2; y = (bounds.height - cardH) / 2
        default:
            if let a = anchor {
                x = max(margin, min(a.x - cardW / 2, bounds.width - cardW - margin))
                y = max(margin, min(a.y, bounds.height - cardH - 48))
            } else {
                x = bounds.width - cardW - margin; y = bounds.height - cardH - 80
            }
        }

        let card = NSView(frame: NSRect(x: round(x), y: round(y), width: cardW, height: cardH))
        card.wantsLayer = true
        styleRoundedLayer(card.layer, radius: min(26, cardH / 2.0), continuous: true, mask: true)
        card.layer?.backgroundColor = NSColor(srgbRed: 0.04, green: 0.04, blue: 0.05, alpha: 0.96).cgColor
        card.layer?.borderWidth = 0.75
        card.layer?.borderColor = NSColor(white: 1.0, alpha: 0.06).cgColor
        card.layer?.shadowColor = NSColor.black.cgColor
        card.layer?.shadowOpacity = 0.36
        card.layer?.shadowRadius = 14
        card.layer?.shadowOffset = CGSize(width: 0, height: -4)

        let bar = NSView(frame: NSRect(x: 0, y: 0, width: 5, height: cardH))
        bar.wantsLayer = true
        bar.layer?.backgroundColor = accent.cgColor
        card.addSubview(bar)

        if let tf = titleField {
            tf.frame = NSRect(x: padX + 4, y: cardH - padY - tf.frame.height,
                              width: cardW - padX * 2 - 4, height: tf.frame.height)
            card.addSubview(tf)
        }
        body.frame = NSRect(x: padX + 4, y: padY, width: ceil(contentW) + 2, height: ceil(bodySize.height))
        card.addSubview(body)
        canvas.addSubview(card)
        if animate, let cl = card.layer { addPopAnimation(to: cl) }
        return card.frame
    }
}
