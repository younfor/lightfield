import AppKit
import Foundation
import QuartzCore

// A separate click-through window masked by the same PID filter as the bar.
// Supports conversational style customization (theme, colors, opacity, corner radius,
// border, font size, and anchor placement) with default SkyDive high-contrast obsidian pill.
final class Captions: NSObject {
    static let defaultFontSize: CGFloat = 14.0
    static let font = NSFont.systemFont(ofSize:defaultFontSize, weight:.medium)
    static let maxLinesPerPage = 4
    static let cellWidthSlack: CGFloat = 12
    private let anchor: NSWindow
    let window = Panel("SkyDive · 字幕",size:NSSize(width:220,height:36))
    var present: (NSPanel) -> Void = { $0.orderFrontRegardless() }
    var cursorProvider: () -> NSPoint = { NSEvent.mouseLocation }
    var duration = 12
    var fontSize: CGFloat = defaultFontSize {
        didSet { fontSize = max(11, min(48, fontSize)) }
    }
    var fillColor: NSColor = NSColor(srgbRed: 0.04, green: 0.04, blue: 0.05, alpha: 0.96)
    var textColor: NSColor = NSColor(white: 0.985, alpha: 1.0)
    var borderColor: NSColor = NSColor(white: 1.0, alpha: 0.08)
    var borderWidth: CGFloat = 0.75
    var cornerRadius: CGFloat = 16.0
    var anchorMode: String = "bar"
    var currentFont: NSFont { NSFont.systemFont(ofSize:fontSize, weight:.medium) }
    var userFont: NSFont { NSFont.systemFont(ofSize:max(11, fontSize - 2.5), weight:.regular) }
    private(set) var last = ""
    private(set) var lastUser = ""
    private(set) var isVisible = false
    private(set) var presentCount = 0
    private(set) var anchoredCursor: NSPoint?
    private(set) var visibleLines: [String] = []
    private var timer: Timer?
    private var page = 0
    private var rows: [String] = []
    private var sequence = 0
    var avoid: NSRect?

    init(anchor: NSWindow) {
        self.anchor = anchor
        super.init()
        window.ignoresMouseEvents = true
        window.becomesKeyOnlyIfNeeded = true
        window.appearance = NSAppearance(named:.darkAqua)
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification,
                     NSWindow.didChangeScreenNotification] {
            NotificationCenter.default.addObserver(self, selector:#selector(anchorChanged(_:)),
                                                   name:name, object:anchor)
        }
    }

    static func placement(below bar: NSRect, size: NSSize, in bounds: NSRect, avoid: NSRect?) -> NSRect {
        let gap: CGFloat = 8
        let x = max(bounds.minX, min(round(bar.midX-size.width/2), bounds.maxX-size.width))
        let below = bar.minY-gap-size.height
        let above = bar.maxY+gap
        var y = below >= bounds.minY ? below : above
        if let mark = avoid?.insetBy(dx:-gap,dy:-gap),
           mark.intersects(NSRect(x:x,y:y,width:size.width,height:size.height)) {
            let pastMark = y == below ? mark.minY-size.height : mark.maxY
            let opposite = y == below ? above : below
            if pastMark >= bounds.minY && pastMark+size.height <= bounds.maxY { y = pastMark }
            else if opposite >= bounds.minY && opposite+size.height <= bounds.maxY { y = opposite }
        }
        return NSRect(x:x,y:max(bounds.minY,min(y,bounds.maxY-size.height)),
                      width:size.width,height:size.height)
    }

    static func placement(near cursor: NSPoint, size: NSSize, in bounds: NSRect,
                          avoid: NSRect? = nil, bar: NSRect? = nil) -> NSRect {
        let margin: CGFloat = 10
        let offsetX: CGFloat = 14
        let offsetY: CGFloat = 16
        let minX = bounds.minX + margin
        let maxX = max(minX, bounds.maxX - size.width - margin)
        let minY = bounds.minY + margin
        let maxY = max(minY, bounds.maxY - size.height - margin)

        var x = cursor.x + offsetX
        if x > maxX {
            x = cursor.x - offsetX - size.width
        }
        x = max(minX, min(round(x), maxX))

        let above = cursor.y + offsetY
        let below = cursor.y - offsetY - size.height
        var y = (above <= maxY) ? above : below
        y = max(minY, min(round(y), maxY))

        var candidate = NSRect(x:x, y:y, width:size.width, height:size.height)
        for obstacle in [avoid, bar].compactMap({ $0 }) {
            let padded = obstacle.insetBy(dx:-8, dy:-8)
            if padded.intersects(candidate) {
                let altY = (candidate.minY >= padded.midY) ? (padded.minY - size.height) : padded.maxY
                if altY >= minY && altY <= maxY {
                    candidate.origin.y = round(altY)
                }
            }
        }
        candidate.origin.x = max(minX, min(candidate.origin.x, maxX))
        candidate.origin.y = max(minY, min(candidate.origin.y, maxY))
        return candidate
    }

    @objc private func anchorChanged(_ notification: Notification) {
        if isVisible && !rows.isEmpty { position(window.frame.size, refreshCursor: false) }
    }

    private func position(_ size: NSSize, refreshCursor: Bool = true) {
        if refreshCursor || anchoredCursor == nil {
            anchoredCursor = cursorProvider()
        }
        let cursor = anchoredCursor ?? NSPoint(x: anchor.frame.midX, y: anchor.frame.minY - 24)
        let screen: NSScreen?
        if anchorMode == "cursor" {
            screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) })
                ?? anchor.screen ?? NSScreen.main
        } else {
            screen = anchor.screen ?? NSScreen.main ?? NSScreen.screens.first
        }
        guard let screen else { return }
        let bounds = screen.visibleFrame
        let margin: CGFloat = 16
        let frame: NSRect
        switch anchorMode {
        case "cursor":
            frame = Self.placement(near:cursor, size:size, in:bounds, avoid:avoid, bar:anchor.frame)
        case "top_right":
            frame = NSRect(x: bounds.maxX - size.width - margin, y: bounds.maxY - size.height - margin,
                           width: size.width, height: size.height)
        case "top_left":
            frame = NSRect(x: bounds.minX + margin, y: bounds.maxY - size.height - margin,
                           width: size.width, height: size.height)
        case "bottom_right":
            frame = NSRect(x: bounds.maxX - size.width - margin, y: bounds.minY + margin,
                           width: size.width, height: size.height)
        case "bottom_left":
            frame = NSRect(x: bounds.minX + margin, y: bounds.minY + margin,
                           width: size.width, height: size.height)
        case "center":
            frame = NSRect(x: round(bounds.midX - size.width / 2), y: round(bounds.midY - size.height / 2),
                           width: size.width, height: size.height)
        default:
            frame = Self.placement(below: anchor.frame, size: size, in: bounds, avoid: avoid)
        }
        if window.frame != frame { window.setFrame(frame,display:false) }
    }

    static func width(_ text: String, font: NSFont = font) -> CGFloat {
        ceil((text as NSString).size(withAttributes:[.font:font]).width)
    }

    static func lines(_ text: String, width limit: CGFloat, font: NSFont = font) -> [String] {
        var result: [String] = []
        var line = ""
        for ch in text {
            if ch.isNewline || (!line.isEmpty && width(line + String(ch), font:font) > limit) {
                if !line.isEmpty { result.append(line) }
                line = ""
            }
            if !ch.isNewline { line.append(ch) }
        }
        if !line.isEmpty { result.append(line) }
        return result
    }

    func applyStyle(fontSize newSize: CGFloat? = nil, duration newDuration: Int? = nil, replay: Bool = false) {
        if let s = newSize { fontSize = s }
        if let d = newDuration { duration = max(0, d) }
        if (isVisible && !rows.isEmpty) || (replay && !last.isEmpty) {
            let text = last
            if !text.isEmpty { show(text, save: true, user: lastUser) }
        }
    }

    func applyTheme(_ style: [String: Any], replay: Bool = false) {
        if let fs = (style["fontSize"] as? NSNumber)?.doubleValue {
            fontSize = CGFloat(fs)
        }
        if let dur = (style["duration"] as? NSNumber)?.doubleValue {
            duration = max(0, Int(round(dur)))
        }
        let opacity = CGFloat((style["captionOpacity"] as? NSNumber)?.doubleValue ?? 0.96)
        if let bg = parseHexColor(style["captionBg"] as? String, alpha: opacity) {
            fillColor = bg
        }
        if let tc = parseHexColor(style["captionText"] as? String, alpha: 1.0) {
            textColor = tc
        }
        let borderAlpha = CGFloat((style["captionBorderAlpha"] as? NSNumber)?.doubleValue ?? 0.12)
        if let bc = parseHexColor(style["captionBorder"] as? String, alpha: borderAlpha) {
            borderColor = bc
        }
        if let bw = (style["borderWidth"] as? NSNumber)?.doubleValue {
            borderWidth = max(0, min(4.0, CGFloat(bw)))
        }
        if let cr = (style["cornerRadius"] as? NSNumber)?.doubleValue {
            cornerRadius = max(4.0, min(36.0, CGFloat(cr)))
        }
        if let anc = style["anchor"] as? String, !anc.isEmpty {
            anchorMode = anc
        }
        if (isVisible && !rows.isEmpty) || (replay && !last.isEmpty) {
            let text = last
            if !text.isEmpty {
                let prevUser = lastUser
                rows = []
                show(text, save: true, user: prevUser)
            }
        }
    }

    func dismiss(forget: Bool = false) {
        sequence += 1
        timer?.invalidate()
        timer = nil
        isVisible = false
        anchoredCursor = nil
        visibleLines = []
        window.orderOut(nil)
        rows = []
        if forget {
            last = ""
            lastUser = ""
        }
    }

    func show(_ text: String, save: Bool = true, user: String? = nil) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { dismiss(); return }
        let trimmedUser = (user ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if isVisible && clean == last && trimmedUser == lastUser && page == rows.count {
            scheduleFade()
            return
        }
        sequence += 1
        timer?.invalidate()
        timer = nil
        if save {
            last = clean
            lastUser = trimmedUser
        }
        let activeFont = currentFont
        let wrapWidth = max(240, min(360, round(fontSize * 23.0)))
        rows = Self.lines(clean, width:wrapWidth, font:activeFont)
        page = 0
        drawPage(refreshCursor: true)
    }

    private func scheduleFade() {
        timer?.invalidate()
        timer = nil
        let token = sequence
        if duration == 0 && page == rows.count { return }
        timer = Timer.scheduledTimer(withTimeInterval:TimeInterval(page < rows.count ? 7 : duration),
                                     repeats:false) { [weak self] _ in
            guard let self, self.sequence == token else { return }
            if self.page < self.rows.count { self.drawPage(refreshCursor: false); return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.28
                self.window.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                guard let self, self.sequence == token else { return }
                self.dismiss()
            }
        }
    }

    private func drawPage(refreshCursor: Bool) {
        let lines = Array(rows.dropFirst(page).prefix(Self.maxLinesPerPage))
        guard !lines.isEmpty else { return }
        visibleLines = lines
        let activeFont = currentFont
        let padX: CGFloat = max(12, round(fontSize * 0.92))
        let padY: CGFloat = max(7, round(fontSize * 0.50))
        let lineH: CGFloat = ceil(fontSize * 1.42)
        let lineGap: CGFloat = max(3, round(fontSize * 0.18))

        let maxLineW = lines.map { Self.width($0, font:activeFont) }.max() ?? 0
        let fieldW = ceil(maxLineW) + Self.cellWidthSlack
        let w = max(92, min(400, fieldW + padX * 2))
        let bodyH = CGFloat(lines.count) * lineH + CGFloat(max(0, lines.count - 1)) * lineGap
        let h = padY * 2 + bodyH
        let size = NSSize(width:w,height:h)
        position(size, refreshCursor: refreshCursor)

        let cornerR: CGFloat = lines.count == 1 ? min(cornerRadius >= 15 ? (h / 2.0) : cornerRadius, h / 2.0) : min(cornerRadius, h / 2.0)
        let scale = (window.screen ?? anchor.screen ?? NSScreen.main)?.backingScaleFactor ?? 2.0
        let root = NSView(frame:NSRect(origin:.zero,size:size))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.clear.cgColor
        root.layer?.contentsScale = scale
        root.layer?.allowsEdgeAntialiasing = true

        let pill = CAShapeLayer()
        pill.frame = NSRect(origin:.zero,size:size)
        pill.contentsScale = scale
        pill.allowsEdgeAntialiasing = true
        let inset = max(0.5, borderWidth / 2.0)
        let rr = max(1, cornerR - inset)
        pill.path = CGPath(roundedRect: NSRect(origin:.zero,size:size).insetBy(dx: inset, dy: inset),
                           cornerWidth: rr, cornerHeight: rr, transform: nil)
        pill.fillColor = fillColor.cgColor
        pill.strokeColor = borderWidth > 0 ? borderColor.cgColor : nil
        pill.lineWidth = borderWidth
        root.layer?.addSublayer(pill)

        let textInsetX = max(10, padX - Self.cellWidthSlack / 2.0)
        let textFieldW = w - textInsetX * 2
        let mdInlineStyle = MarkdownRenderer.Style(
            baseFontSize: fontSize,
            baseWeight: .medium,
            textColor: textColor,
            accentColor: NSColor(srgbRed: 0.35, green: 0.80, blue: 0.99, alpha: 1.0),
            hintColor: textColor.withAlphaComponent(0.68),
            codeBgColor: textColor.withAlphaComponent(0.14),
            lineSpacing: 1.0,
            paragraphSpacing: 0,
            alignment: lines.count == 1 ? .center : .left,
            compactInlineOnly: true
        )
        let hasInlineMd = lines.contains { $0.contains("**") || $0.contains("`") || $0.contains("~~") || $0.contains("](") }
        var yTop = h - padY
        for (i, line) in lines.enumerated() {
            yTop -= lineH
            let tField = NSTextField(labelWithString: line)
            tField.font = activeFont
            tField.textColor = textColor
            tField.alignment = lines.count == 1 ? .center : .left
            if hasInlineMd {
                tField.attributedStringValue = MarkdownRenderer.render(line, style: mdInlineStyle)
            }
            tField.lineBreakMode = .byClipping
            tField.usesSingleLineMode = true
            tField.frame = NSRect(x:textInsetX, y:round(yTop), width:textFieldW, height:lineH)
            root.addSubview(tField)
            if i + 1 < lines.count { yTop -= lineGap }
        }
        window.contentView = root
        window.invalidateShadow()
        window.alphaValue = 1
        if !isVisible {
            isVisible = true
            presentCount += 1
            present(window)
        }
        page += lines.count
        scheduleFade()
    }
}
