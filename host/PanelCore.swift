import AppKit
import ApplicationServices
import Foundation
import QuartzCore

// Shared palette & visual theme tokens applied across Pill, Captions, TaskDrawer,
// FloatingNotesWindow, and AgentCursorOverlay so conversational style changes stay cohesive.
enum PanelPalette {
    static let background = NSColor(srgbRed: 40/255, green: 38/255, blue: 36/255, alpha: 1)
    static let drawerBg = NSColor(srgbRed: 34/255, green: 33/255, blue: 32/255, alpha: 0.96)
    static let cardRowBg = NSColor(white: 1, alpha: 0.06)
    static let hint = NSColor(srgbRed: 180/255, green: 178/255, blue: 176/255, alpha: 1)
    static let blue = NSColor(srgbRed: 30/255, green: 100/255, blue: 142/255, alpha: 1)
    static let green = NSColor(srgbRed: 52/255, green: 211/255, blue: 153/255, alpha: 1)
}

struct PanelTheme {
    var surfaceBg: NSColor = PanelPalette.drawerBg
    var rowBg: NSColor = PanelPalette.cardRowBg
    var textColor: NSColor = .white
    var hintColor: NSColor = PanelPalette.hint
    var accentColor: NSColor = PanelPalette.blue
    var borderColor: NSColor = NSColor.white.withAlphaComponent(0.16)
    var isLight: Bool = false

    static func from(style: [String: Any], fallbackBg: NSColor, fallbackText: NSColor,
                     fallbackAccent: NSColor) -> PanelTheme {
        let bg = parseHexColor(style["captionBg"] as? String, alpha: 0.96)
            ?? parseHexColor(style["pillBg"] as? String, alpha: 0.96)
            ?? fallbackBg
        let txt = parseHexColor(style["captionText"] as? String, alpha: 1.0)
            ?? parseHexColor(style["pillText"] as? String, alpha: 1.0)
            ?? fallbackText
        let acc = parseHexColor(style["pillAccent"] as? String, alpha: 1.0) ?? fallbackAccent
        let borderAlpha = (style["captionBorderAlpha"] as? NSNumber)?.doubleValue ?? 0.16
        let border = parseHexColor(style["captionBorder"] as? String, alpha: CGFloat(max(0.08, min(0.85, borderAlpha))))
            ?? txt.withAlphaComponent(0.16)
        let rgb = bg.usingColorSpace(.sRGB) ?? bg
        let lum = 0.299 * rgb.redComponent + 0.587 * rgb.greenComponent + 0.114 * rgb.blueComponent
        let light = lum > 0.62
        return PanelTheme(
            surfaceBg: bg,
            rowBg: light ? NSColor.black.withAlphaComponent(0.05) : NSColor.white.withAlphaComponent(0.06),
            textColor: txt,
            hintColor: txt.withAlphaComponent(0.64),
            accentColor: acc,
            borderColor: border,
            isLight: light
        )
    }
}

/// Resolve the active display under the mouse cursor (falling back to main / primary screen)
/// so overlays, notes, and virtual cursor follow the user seamlessly across multi-monitor setups.
func activeDisplayScreen(preferring point: NSPoint? = nil, fallback: NSScreen? = nil) -> NSScreen? {
    let pt = point ?? NSEvent.mouseLocation
    if let hit = NSScreen.screens.first(where: { $0.frame.contains(pt) }) {
        return hit
    }
    return fallback ?? NSScreen.main ?? NSScreen.screens.first
}

// Crisp Retina rounded mask image for NSVisualEffectView so behind-window blur
// never bleeds rectangularly into corners or produces aliased edges.
func roundedMaskImage(cornerRadius: CGFloat, scale: CGFloat = NSScreen.main?.backingScaleFactor ?? 2.0) -> NSImage {
    let r = max(1, ceil(cornerRadius))
    let side = r * 2 + 2
    let s = max(1, scale)
    let px = Int(ceil(side * s))
    let img = NSImage(size: NSSize(width: side, height: side))
    if let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) {
        rep.size = NSSize(width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.shouldAntialias = true
            ctx.imageInterpolation = .high
            NSColor.clear.setFill()
            NSRect(x: 0, y: 0, width: side, height: side).fill()
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: side, height: side),
                         xRadius: r, yRadius: r).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        img.addRepresentation(rep)
    }
    img.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
    img.resizingMode = .stretch
    return img
}

// Smooth anti-aliased rounded layer helper (continuous squircle curve + Retina scale + edge AA).
func styleRoundedLayer(_ layer: CALayer?, radius: CGFloat, continuous: Bool = true,
                       scale: CGFloat? = nil, mask: Bool = true) {
    guard let layer else { return }
    let s = scale ?? NSScreen.main?.backingScaleFactor ?? 2.0
    layer.contentsScale = s
    layer.cornerRadius = radius
    if #available(macOS 10.15, *) {
        layer.cornerCurve = continuous ? .continuous : .circular
    }
    layer.masksToBounds = mask
    layer.allowsEdgeAntialiasing = true
}

// A non-activating panel keeps the target app in front when a task is submitted.
final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(_ title: String, size: NSSize, sharingType: NSWindow.SharingType = .none,
         nonactivating: Bool = true) {
        super.init(contentRect:NSRect(origin:.zero,size:size),
                   styleMask: nonactivating ? [.borderless, .nonactivatingPanel] : [.borderless],
                   backing:.buffered,defer:false)
        self.title = title
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        hidesOnDeactivate = false
        self.sharingType = sharingType
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        appearance = NSAppearance(named:.darkAqua)
    }
}

func emit(_ object: [String: Any]) {
    if var data = try? JSONSerialization.data(withJSONObject: object) {
        data.append(10)
        FileHandle.standardOutput.write(data)
    }
}

// AppKit reports visibleFrame from the lower left. Ignore the menu bar
// and use only an unambiguous side/bottom reservation on the primary screen.
func dockBand(_ f: CGRect, _ visible: CGRect) -> [Int] {
    let w=Int(f.width), h=Int(f.height)
    let left=Int(visible.minX-f.minX), right=Int(f.maxX-visible.maxX)
    let bottom=Int(visible.minY-f.minY)
    let bands=[[0,0,left,h],[w-right,0,right,h],[0,h-bottom,w,bottom]]
        .filter { (22...180).contains(min($0[2],$0[3])) }
    return bands.count == 1 ? bands[0] : []
}

enum TargetIssue: String {
    case state, screen, focus, point, panel, covered, unverified
    var message: String {
        switch self {
        case .state: return "操作已暂停或已失效，未执行。"
        case .screen: return "主屏或启动栏位置已变，未执行。"
        case .focus: return "前台应用或目标窗口已切换，未执行。"
        case .point: return "目标位置不在主屏内，未执行。"
        case .panel: return "浮窗挡住了目标，请移开浮窗后重试。"
        case .covered: return "其他窗口挡住了目标，未执行。"
        case .unverified: return "无法确认目标属于当前窗口，未执行。"
        }
    }
}

// Quartz lists surfaces, including transparent desktop and application layers.
// Ask the OS which window owns the point before allowing either exception.
func focusedHit(_ point: CGPoint, pid: Int, bounds: CGRect, allowShadowPress: Bool) -> Bool {
    guard AXIsProcessTrusted() else { return false }
    let system = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(system,0.08)
    func read(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,key as CFString,&value) == .success else { return nil }
        return value
    }
    var hit: AXUIElement?
    var owner: pid_t = 0
    guard AXUIElementCopyElementAtPosition(system,Float(point.x),Float(point.y),&hit) == .success,
          let element = hit, AXUIElementGetPid(element,&owner) == .success, Int(owner) == pid,
          let focused = read(AXUIElementCreateApplication(owner),kAXFocusedWindowAttribute),
          CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
    let window = focused as! AXUIElement
    func matches(_ candidate: AXUIElement, _ subrole: String) -> Bool {
        guard read(candidate,kAXSubroleAttribute) as? String == subrole,
              read(candidate,kAXModalAttribute) as? Bool == false,
              (read(candidate,"AXSheets") as? [Any] ?? []).isEmpty,
              let pos = read(candidate,kAXPositionAttribute), CFGetTypeID(pos) == AXValueGetTypeID(),
              let size = read(candidate,kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return false }
        var origin = CGPoint.zero, extent = CGSize.zero
        return AXValueGetValue(pos as! AXValue,.cgPoint,&origin)
            && AXValueGetValue(size as! AXValue,.cgSize,&extent)
            && CGRect(origin:origin,size:extent) == bounds
    }
    guard matches(window,kAXStandardWindowSubrole) else { return false }
    if CFEqual(element,window) { return true }
    guard let actual = read(element,kAXWindowAttribute),
          CFGetTypeID(actual) == AXUIElementGetTypeID() else { return false }
    if CFEqual(actual,window) { return true }
    // A same-sized accessibility shadow can own the point while the
    // element token addresses the focused window directly. Never permit
    // coordinates, keyboard input or an actual control in that overlay.
    return allowShadowPress && read(element,kAXRoleAttribute) as? String == kAXGroupRole
        && matches(actual as! AXUIElement,kAXUnknownSubrole)
}

func obstruction(_ windows: [[String:Any]], at point: CGPoint, front: [Int], screen: CGRect,
                 isDock: (Int) -> Bool = { NSRunningApplication(processIdentifier:pid_t($0))?.bundleIdentifier == "com.apple.dock" },
                 isNotificationHost: (Int) -> Bool = { NSRunningApplication(processIdentifier:pid_t($0))?.bundleIdentifier == "com.apple.notificationcenterui" },
                 isDriverOverlay: (Int) -> Bool = { NSRunningApplication(processIdentifier:pid_t($0))?.bundleIdentifier == "com.trycua.driver" },
                 elementPress: Bool = false,
                 ignoredWindows: Set<Int> = [],
                 ownsPoint: (CGPoint,Int,CGRect,Bool) -> Bool = focusedHit) -> TargetIssue? {
    func rect(_ entry: [String:Any]) -> CGRect? {
        guard let raw = entry[kCGWindowBounds as String] as? [String:Any] else { return nil }
        return CGRect(dictionaryRepresentation:raw as CFDictionary)
    }
    guard front.count == 2, front[1] > 0,
          let index = windows.firstIndex(where: { $0[kCGWindowNumber as String] as? Int == front[1] }),
          windows[index][kCGWindowOwnerPID as String] as? Int == front[0],
          windows[index][kCGWindowLayer as String] as? Int == 0,
          (windows[index][kCGWindowAlpha as String] as? Double ?? 1) > 0,
          let target = rect(windows[index]), target.contains(point) else { return .focus }
    var needsHit = false
    var hasShadow = false
    for entry in windows.prefix(index) {
        if let wid = entry[kCGWindowNumber as String] as? Int, ignoredWindows.contains(wid) { continue }
        guard let layer = entry[kCGWindowLayer as String] as? Int, layer >= 0,
              (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0,
              let frame = rect(entry),
              frame.insetBy(dx:-screen.width/1000,dy:-screen.height/1000).contains(point) else { continue }
        guard let owner = entry[kCGWindowOwnerPID as String] as? Int else { return .covered }
        let desktopLayer = layer == CGWindowLevelForKey(.dockWindow) && frame == screen && isDock(owner)
        let shadow = layer == 0 && owner == front[0] && frame == target
            && (entry[kCGWindowName as String] as? String ?? "").isEmpty
            && !(windows[index][kCGWindowName as String] as? String ?? "").isEmpty
        let systemSurface = frame == screen && layer == CGWindowLevelForKey(.dockWindow)+1
            && isNotificationHost(owner)
        let driverOverlay = layer == 0 && frame == screen
            && (entry[kCGWindowName as String] as? String ?? "").isEmpty
            && isDriverOverlay(owner)
        guard desktopLayer || systemSurface || shadow || driverOverlay else { return .covered }
        if shadow { hasShadow = true }
        needsHit = true
    }
    return needsHit && !ownsPoint(point,front[0],target,hasShadow && elementPress) ? .unverified : nil
}

struct Options {
    enum Access: String, CaseIterable { case read = "只读", step = "单步实操", multi = "多步实操" }
    static let hasQ4 = ProcessInfo.processInfo.environment["SKYDIVE_LOCAL_Q4"] == "1"
    static let hasOmni = !hasQ4 && ProcessInfo.processInfo.environment["SKYDIVE_LOCAL_OMNI"] == "1"
    static let localASR = ProcessInfo.processInfo.environment["SKYDIVE_LOCAL_ASR"] == "1"
    static let canSwitchDuplex = !hasQ4 && !hasOmni && !localASR
    static let routes: [(Int,String)] = hasQ4 ? [(6,"RTA 纯 ASR + 本地 Qwen4")] :
        localASR ? [(4,"本地 Qwen3-ASR + 官方 DeepSeek low"),(7,"本地 Qwen3-ASR + Magpie GPT-6.1 Terra + 4B"),(8,"本地 Qwen3-ASR + Magpie GPT-6.1 Terra 纯看图")] :
        [(0,"RTA 直接看图"),(1,"单路 + 方舟"),(2,"双路 + 方舟"),(3,"三路 + 方舟"),(4,"RTA 纯 ASR + 官方 DeepSeek"),(7,"RTA 纯 ASR + Magpie GPT-6.1 Terra + 4B"),(8,"RTA 纯 ASR + Magpie GPT-6.1 Terra 纯看图")]
        + (hasOmni ? [(5,"本地 Qwen3-Omni · 双工")] : [])
    static let delays = [50,100,200,300,400,500]
    var access = Access.read
    init(startMulti: Bool = false) {
        if startMulti {
            access = .multi
            hybridAgent = true
        }
        if Options.localASR {
            interval = 100
            chains = false
        }
    }
    var route = Options.hasQ4 ? 6 : Options.hasOmni ? 5 : 4
    var q4Duplex = Options.hasQ4 && ProcessInfo.processInfo.environment["SKYDIVE_Q4_DUPLEX"] == "1"
    var qwenLive = ProcessInfo.processInfo.environment["SKYDIVE_QWEN_LIVE"] == "1"
    var hybridAgent = true
    var claudeModel = ProcessInfo.processInfo.environment["SKYDIVE_CLAUDE_MODEL"] ?? ""
    var local: Bool { route == 5 || route == 6 }
    var planner: Bool { route == 4 || route == 7 || route == 8 || local }
    var speak = false
    var duplexSpeak = ProcessInfo.processInfo.environment["SKYDIVE_SPEAK"] == "1"
    var toolMode = ProcessInfo.processInfo.environment["SKYDIVE_TOOL_MODE"] == "1"
    var interval = 300
    var zoom = false
    var localDock = true
    var useControls = true
    var chains = true
    var dock: [Int] {
        guard localDock, access == .multi, planner,
              let screen = NSScreen.screens.first else { return [] }
        return dockBand(screen.frame,screen.visibleFrame)
    }
    var voiceNotice: String {
        if qwenLive { return "Qwen3.8 Omni Live 实时看屏+防打断，执行交给 " + ((route == 7 || route == 8) ? "GPT-6.1 Terra" : "DeepSeek") }
        if Options.localASR { return (route == 7 || route == 8) ? "本地 Qwen3-ASR 转写，Magpie GPT-6.1 Terra 按需看屏" : "本地 Qwen3-ASR 转写，官方 DeepSeek low 按需看屏" }
        if route == 6 && q4Duplex { return "本地 Qwen4 全双工，画面留在本机" }
        return route == 6 ? "RTA 只收语音，画面留在本机" : local ? "语音与画面仅交给本机 Omni" : (route == 7 || route == 8) ? "RTA 只收语音，Magpie GPT-6.1 Terra 按需看屏" : route == 4 ? "RTA 只收语音，官方 DeepSeek 按需看屏" : "说话时上传本句语音与主屏"
    }

    var request: [String:Any] {
        ["route":route,"interval":interval,"zoom":route != 0 && !local && zoom,
         "speak":route == 5 && speak,
         "drive":access != .read,"multi":access == .multi && route != 0,"dock":dock,
         "ax":useControls && access == .multi && planner,
         "chains":chains && useControls && access == .multi && (route == 4 || route == 7 || route == 8)]
    }
}

// Parse #RRGGBB hex strings into sRGB NSColor for conversational UI theme customization.
func parseHexColor(_ raw: String?, alpha: CGFloat = 1.0) -> NSColor? {
    guard let raw else { return nil }
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard s.hasPrefix("#"), s.count == 7, let hex = UInt32(s.dropFirst(), radix: 16) else { return nil }
    return NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
        green: CGFloat((hex >> 8) & 0xFF) / 255.0,
        blue: CGFloat(hex & 0xFF) / 255.0,
        alpha: max(0, min(1, alpha))
    )
}

// Animated pulsing thinking/activity dots (3-dot wave) inspired by original Skydive's
// ComposerWorkingPill / Blossom pulse so thinking/working feels alive without mechanical text.
final class ThinkingIndicatorView: NSView {
    private var dots: [CALayer] = []
    private var isAnimating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        let d: CGFloat = 5.0
        let gap: CGFloat = 4.0
        let startX: CGFloat = 2.0
        let cy = frameRect.height / 2.0
        for i in 0..<3 {
            let dot = CALayer()
            dot.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            dot.position = CGPoint(x: startX + d / 2.0 + CGFloat(i) * (d + gap), y: cy)
            dot.cornerRadius = d / 2.0
            dot.backgroundColor = NSColor.systemCyan.cgColor
            dot.opacity = 0.5
            layer?.addSublayer(dot)
            dots.append(dot)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setActive(_ active: Bool, color: NSColor) {
        let cg = color.cgColor
        for dot in dots { dot.backgroundColor = cg }
        isHidden = !active
        if active == isAnimating { return }
        isAnimating = active
        for (idx, dot) in dots.enumerated() {
            dot.removeAllAnimations()
            guard active else {
                dot.opacity = 0.5
                continue
            }
            let now = CACurrentMediaTime() + Double(idx) * 0.16
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 0.28
            pulse.toValue = 1.0
            pulse.duration = 0.52
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pulse.beginTime = now
            dot.add(pulse, forKey: "pulse")

            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 0.78
            scale.toValue = 1.25
            scale.duration = 0.52
            scale.autoreverses = true
            scale.repeatCount = .infinity
            scale.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            scale.beginTime = now
            dot.add(scale, forKey: "scale")
        }
    }
}

/// The expiry and every displayed second use the same monotonic deadline.
/// AppKit only. A single overlay can own several callouts with one lifetime.
final class DismissCountdown {
    private var pending: DispatchWorkItem?
    private var labels: [NSTextField] = []
    // HTML cards provide a persistent inline field. Markdown still owns badges.
    weak var inlineLabel: NSTextField?
    var inlineColor: NSColor = .white { didSet { updateInlineColor() } }
    private var urgent = false
    private func updateInlineColor() {
        inlineLabel?.textColor = urgent ? .systemOrange : inlineColor
    }
    var visibleText: String { inlineLabel?.stringValue ?? labels.first?.stringValue ?? "" }

    func addBadge(below rect: NSRect, in parent: NSView) {
        let badge = NSView(frame: NSRect(x: max(0, rect.maxX - 104),
                                         y: max(0, rect.minY - 32), width: 104, height: 24))
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor(srgbRed: 0.045, green: 0.10, blue: 0.15, alpha: 0.94).cgColor
        badge.layer?.cornerRadius = 12
        badge.layer?.borderWidth = 1
        badge.layer?.borderColor = NSColor.white.withAlphaComponent(0.19).cgColor
        let label = NSTextField(labelWithString: "")
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        label.alignment = .center
        label.frame = badge.bounds.insetBy(dx: 2, dy: 3)
        badge.addSubview(label)
        parent.addSubview(badge)
        labels.append(label)
    }

    func cancel() {
        pending?.cancel()
        pending = nil
        inlineLabel?.stringValue = ""
        urgent = false
        for label in labels { label.superview?.removeFromSuperview() }
        labels.removeAll()
    }

    func start(seconds: TimeInterval, onExpire: @escaping () -> Void) {
        pending?.cancel()
        guard seconds.isFinite, seconds > 0 else { cancel(); return }
        refresh(deadline: .now() + seconds, onExpire: onExpire)
    }

    private func refresh(deadline: DispatchTime, onExpire: @escaping () -> Void) {
        let now = DispatchTime.now()
        guard now < deadline else {
            cancel()
            onExpire()
            return
        }
        var next = deadline
        if !labels.isEmpty || inlineLabel != nil {
            let remaining = Int(ceil(Double(deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1e9))
            urgent = remaining <= 5
            inlineLabel?.stringValue = "\(remaining) 秒后关闭"
            updateInlineColor()
            for label in labels {
                label.stringValue = "\(remaining) 秒后关闭"
                label.textColor = remaining <= 5 ? .systemOrange : .white
            }
            next = deadline - Double(remaining - 1)
        }
        let work = DispatchWorkItem { [weak self] in
            self?.refresh(deadline: deadline, onExpire: onExpire)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: next, execute: work)
    }
}
