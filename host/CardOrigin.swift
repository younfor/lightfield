import AppKit
import ApplicationServices

/// Navigation belongs to the issuer. The reply bridge may later bind a
/// different session. Never let rendered HTML or a reply change this link.
final class CardOrigin {
    private enum Action {
        case link(URL)
        case app(String, String)
        case terminal([String: Any])
    }
    private let action: Action
    var url: URL? {
        if case .link(let url) = action { return url }
        return nil
    }
    let name: String
    var hint: String {
        switch action {
        case .app: return "打开 " + name + " · 有会话标识时尝试定位"
        case .terminal: return "回到原终端 · " + name
        case .link: return "回到原会话 · " + name
        }
    }

    init?(source: [String: Any], link: String?, native: [String: Any]? = nil) {
        if let link, !link.isEmpty {
            guard link.utf8.count <= 2048, !link.contains("\\"),
                  link.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
                  let url = URL(string: link), let host = url.host, !host.isEmpty,
                  url.user == nil, url.password == nil else { return nil }
            if url.scheme == "codex", host == "threads",
               let id = UUID(uuidString: String(url.path.dropFirst())),
               link.lowercased() == "codex://threads/" + id.uuidString.lowercased() {
                name = "Codex"
            } else if link.range(of: #"^claude://code/continue\?session=local_[A-Za-z0-9-]{1,64}$"#,
                                 options: .regularExpression) != nil {
                name = "Claude Code"
            } else if url.scheme == "claude", host == "claude.ai",
                      let id = UUID(uuidString: url.lastPathComponent),
                      link.lowercased() == "claude://claude.ai/chat/" + id.uuidString.lowercased() {
                name = "Claude"
            } else if url.scheme == "https", link.hasPrefix("https://") {
                name = host
            } else { return nil }
            action = .link(url)
            return
        }
        if source["id"] == nil, let native, !native.isEmpty {
            let apps = ["codex": ("Codex", "com.openai.codex"),
                        "claude": ("Claude", "com.anthropic.claudefordesktop"),
                        "antigravity": ("Antigravity", "com.google.antigravity")]
            guard let client = native["client"] as? String, let app = apps[client] else { return nil }
            switch native["kind"] as? String {
            case "terminal":
                guard let terminal = native["terminal"] as? String, ["Terminal", "iTerm2"].contains(terminal),
                      let pid = native["pid"] as? Int, pid > 1, let started = native["started"] as? String,
                      let tty = native["tty"] as? String else { return nil }
                name = app.0 + " CLI · " + terminal
                action = .terminal(["pid":pid, "started":started, "tty":tty, "client":client, "terminal":terminal])
            case "app":
                let id = native["session"] as? String ?? ""
                guard id.isEmpty || UUID(uuidString: id) != nil else { return nil }
                name = app.0
                action = .app(app.1, id)
            default: return nil
            }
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
        action = .link(url)
        name = "SuperA"
    }

    func open(using openURL: (URL) -> Bool = { NSWorkspace.shared.open($0) },
              completion: @escaping (String?) -> Void) {
        switch action {
        case .link(let url):
            completion(openURL(url) ? nil : "无法打开原会话 · " + name)
        case .terminal(let target):
            DispatchQueue.global(qos: .userInitiated).async {
                let ok = Self.focusTerminal(target)
                DispatchQueue.main.async {
                    completion(ok ? nil : "无法定位原终端，请检查标签页是否还在及自动化权限")
                }
            }
        case .app(let bundle, let id):
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
            guard apps.count == 1, let app = apps.first else {
                completion("未找到唯一的 " + name + " 进程")
                return
            }
            let pid = app.processIdentifier
            DispatchQueue.global(qos: .userInitiated).async {
                let selected = Self.selectConversation(pid: pid, id: id)
                DispatchQueue.main.async {
                    guard !app.isTerminated, app.activate(options: []) else {
                        completion("无法打开 " + self.name)
                        return
                    }
                    completion(selected ? nil : "已切到 " + self.name + "，未能定位到原会话")
                }
            }
        }
    }

    private static func focusTerminal(_ target: [String: Any]) -> Bool {
        guard let bridge = ProcessInfo.processInfo.environment["LIGHTFIELD_CARD_BRIDGE"],
              let payload = try? JSONSerialization.data(withJSONObject: target) else { return false }
        let script = URL(fileURLWithPath: bridge).deletingLastPathComponent().appendingPathComponent("card_navigation.py")
        let process = Process(), input = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-IB", script.path]
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            defer { try? input.fileHandleForWriting.close() }
            try input.fileHandleForWriting.write(contentsOf: payload)
        } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    // Some desktop clients expose conversation identifiers on a sidebar link
    // or tab but no URL scheme for an existing chat. Never search by title,
    // inspect message text, prompt for accessibility access, or type anything.
    static func matches(_ identifier: String, id: String) -> Bool {
        guard UUID(uuidString: id) != nil else { return false }
        return ["conversation-", "conversation:", "session-", "session:", "chat-", ""]
            .contains { identifier.lowercased() == $0 + id.lowercased() }
    }

    private static func selectConversation(pid: pid_t, id: String) -> Bool {
        guard !id.isEmpty, AXIsProcessTrusted() else { return false }
        func value(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
            var result: CFTypeRef?
            AXUIElementCopyAttributeValue(element, attribute as CFString, &result)
            return result
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.75
        var queue = value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        var index = 0
        while index < queue.count && index < 900 && ProcessInfo.processInfo.systemUptime < deadline {
            let element = queue[index]
            index += 1
            let role = value(element, kAXRoleAttribute) as? String ?? ""
            if ["AXLink","AXRadioButton","AXTab","AXRow"].contains(role),
               [kAXIdentifierAttribute, "AXDOMIdentifier"].contains(where: {
                   matches(value(element, $0) as? String ?? "", id: id)
               }) {
                return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
            }
            if !["AXStaticText", "AXTextField", "AXTextArea"].contains(role),
               let children = value(element, kAXChildrenAttribute) as? [AXUIElement] {
                queue.append(contentsOf: children.prefix(max(0, 900 - queue.count)))
            }
        }
        return false
    }
}
