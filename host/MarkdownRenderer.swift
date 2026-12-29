import AppKit
import Foundation

// Fast, zero-dependency native Markdown -> NSAttributedString renderer for SkyDive's
// TaskDrawer cards, OverlayCanvas callout cards, Captions inline emphasis, and FloatingNotesWindow.
// Supports headings (#/##/###), bold (**text**), italic (*text*), strikethrough (~~text~~),
// inline code (`code`), fenced code blocks (```), bullet & numbered lists, blockquotes (>),
// horizontal rules (---), and markdown links ([label](url)).
enum MarkdownRenderer {
    struct Style {
        let baseFontSize: CGFloat
        let baseWeight: NSFont.Weight
        let textColor: NSColor
        let accentColor: NSColor
        let hintColor: NSColor
        let codeBgColor: NSColor
        let lineSpacing: CGFloat
        let paragraphSpacing: CGFloat
        let alignment: NSTextAlignment
        let compactInlineOnly: Bool

        init(
            baseFontSize: CGFloat = 13.5,
            baseWeight: NSFont.Weight = .regular,
            textColor: NSColor = .white,
            accentColor: NSColor = NSColor(srgbRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0),
            hintColor: NSColor = NSColor(white: 0.72, alpha: 1.0),
            codeBgColor: NSColor = NSColor(white: 1.0, alpha: 0.10),
            lineSpacing: CGFloat = 3.5,
            paragraphSpacing: CGFloat = 4.0,
            alignment: NSTextAlignment = .left,
            compactInlineOnly: Bool = false
        ) {
            self.baseFontSize = baseFontSize
            self.baseWeight = baseWeight
            self.textColor = textColor
            self.accentColor = accentColor
            self.hintColor = hintColor
            self.codeBgColor = codeBgColor
            self.lineSpacing = lineSpacing
            self.paragraphSpacing = paragraphSpacing
            self.alignment = alignment
            self.compactInlineOnly = compactInlineOnly
        }
    }

    static func render(_ markdown: String, style: Style) -> NSAttributedString {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        if style.compactInlineOnly {
            return renderInline(normalized, baseFont: NSFont.systemFont(ofSize: style.baseFontSize, weight: style.baseWeight),
                                color: style.textColor, style: style, alignment: style.alignment)
        }

        let lines = normalized.components(separatedBy: "\n")
        let result = NSMutableAttributedString()
        let baseFont = NSFont.systemFont(ofSize: style.baseFontSize, weight: style.baseWeight)
        let h1Font = NSFont.systemFont(ofSize: style.baseFontSize + 2.5, weight: .bold)
        let h2Font = NSFont.systemFont(ofSize: style.baseFontSize + 1.2, weight: .semibold)
        let h3Font = NSFont.systemFont(ofSize: style.baseFontSize + 0.4, weight: .semibold)
        let codeFont = NSFont.monospacedSystemFont(ofSize: max(11.0, style.baseFontSize - 1.2), weight: .regular)

        var inCodeBlock = false
        var codeBuffer: [String] = []

        func appendLine(_ attr: NSAttributedString) {
            if result.length > 0 {
                result.append(NSAttributedString(string: "\n", attributes: [.font: baseFont]))
            }
            result.append(attr)
        }

        func flushCodeBlock() {
            guard !codeBuffer.isEmpty else { return }
            let joined = codeBuffer.joined(separator: "\n")
            codeBuffer.removeAll()
            let para = NSMutableParagraphStyle()
            para.lineSpacing = max(2.0, style.lineSpacing - 1.0)
            para.paragraphSpacing = style.paragraphSpacing
            para.firstLineHeadIndent = 8
            para.headIndent = 8
            para.tailIndent = -6
            let block = NSAttributedString(string: joined, attributes: [
                .font: codeFont,
                .foregroundColor: style.accentColor,
                .backgroundColor: style.codeBgColor,
                .paragraphStyle: para,
            ])
            appendLine(block)
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inCodeBlock {
                    flushCodeBlock()
                    inCodeBlock = false
                } else {
                    inCodeBlock = true
                }
                continue
            }
            if inCodeBlock {
                codeBuffer.append(rawLine)
                continue
            }
            if trimmed.isEmpty {
                if result.length > 0 {
                    let spacer = NSMutableParagraphStyle()
                    spacer.maximumLineHeight = max(5, style.baseFontSize * 0.45)
                    appendLine(NSAttributedString(string: " ", attributes: [
                        .font: NSFont.systemFont(ofSize: 4),
                        .paragraphStyle: spacer,
                    ]))
                }
                continue
            }
            // Horizontal rule: --- / *** / ___
            if trimmed.count >= 3,
               trimmed.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" || $0 == " " }),
               trimmed.replacingOccurrences(of: " ", with: "").count >= 3 {
                let para = NSMutableParagraphStyle()
                para.paragraphSpacing = style.paragraphSpacing
                appendLine(NSAttributedString(string: "────────────────────", attributes: [
                    .font: NSFont.systemFont(ofSize: max(9, style.baseFontSize - 3)),
                    .foregroundColor: style.hintColor.withAlphaComponent(0.35),
                    .paragraphStyle: para,
                ]))
                continue
            }
            // Headings
            if let content = stripPrefix(trimmed, "# ") {
                appendLine(renderBlock(content, font: h1Font, color: style.accentColor, style: style,
                                       extraSpacingBefore: result.length > 0 ? 4 : 0))
                continue
            }
            if let content = stripPrefix(trimmed, "## ") {
                appendLine(renderBlock(content, font: h2Font, color: style.accentColor, style: style,
                                       extraSpacingBefore: result.length > 0 ? 3 : 0))
                continue
            }
            if let content = stripPrefix(trimmed, "### ") ?? stripPrefix(trimmed, "#### ") {
                appendLine(renderBlock(content, font: h3Font, color: style.textColor, style: style,
                                       extraSpacingBefore: result.length > 0 ? 2 : 0))
                continue
            }
            // Blockquote
            if let content = stripPrefix(trimmed, "> ") ?? (trimmed == ">" ? "" : nil) {
                let para = NSMutableParagraphStyle()
                para.lineSpacing = style.lineSpacing
                para.paragraphSpacing = style.paragraphSpacing
                para.firstLineHeadIndent = 8
                para.headIndent = 14
                let lineAttr = NSMutableAttributedString(string: "▎ ", attributes: [
                    .font: baseFont,
                    .foregroundColor: style.accentColor.withAlphaComponent(0.75),
                    .paragraphStyle: para,
                ])
                lineAttr.append(renderInline(content, baseFont: baseFont, color: style.hintColor, style: style, paragraphStyle: para))
                appendLine(lineAttr)
                continue
            }
            // Unordered list item (- / * / •)
            if let content = stripBullet(rawLine) {
                let indent = leadingSpaces(rawLine)
                let para = NSMutableParagraphStyle()
                para.lineSpacing = style.lineSpacing
                para.paragraphSpacing = max(2.0, style.paragraphSpacing - 1.0)
                let lead: CGFloat = CGFloat(min(indent, 6)) * 5.0
                para.firstLineHeadIndent = lead
                para.headIndent = lead + 14.0
                let lineAttr = NSMutableAttributedString(string: "• ", attributes: [
                    .font: NSFont.systemFont(ofSize: style.baseFontSize, weight: .bold),
                    .foregroundColor: style.accentColor,
                    .paragraphStyle: para,
                ])
                lineAttr.append(renderInline(content, baseFont: baseFont, color: style.textColor, style: style, paragraphStyle: para))
                appendLine(lineAttr)
                continue
            }
            // Ordered list item (1. / 2. ...)
            if let (marker, content) = stripOrdered(rawLine) {
                let indent = leadingSpaces(rawLine)
                let para = NSMutableParagraphStyle()
                para.lineSpacing = style.lineSpacing
                para.paragraphSpacing = max(2.0, style.paragraphSpacing - 1.0)
                let lead: CGFloat = CGFloat(min(indent, 6)) * 5.0
                para.firstLineHeadIndent = lead
                para.headIndent = lead + 18.0
                let lineAttr = NSMutableAttributedString(string: marker + " ", attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: style.baseFontSize, weight: .semibold),
                    .foregroundColor: style.accentColor,
                    .paragraphStyle: para,
                ])
                lineAttr.append(renderInline(content, baseFont: baseFont, color: style.textColor, style: style, paragraphStyle: para))
                appendLine(lineAttr)
                continue
            }
            // Regular paragraph line
            appendLine(renderBlock(rawLine, font: baseFont, color: style.textColor, style: style, extraSpacingBefore: 0))
        }

        if inCodeBlock {
            flushCodeBlock()
        }
        return result
    }

    /// Plain-text projection after stripping inline Markdown markers (for accurate width/line wrapping).
    static func plainText(_ markdown: String) -> String {
        render(markdown, style: Style(compactInlineOnly: true)).string
    }

    private static func stripPrefix(_ s: String, _ prefix: String) -> String? {
        guard s.hasPrefix(prefix) else { return nil }
        return String(s.dropFirst(prefix.count))
    }

    private static func leadingSpaces(_ s: String) -> Int {
        var n = 0
        for ch in s {
            if ch == " " { n += 1 }
            else if ch == "\t" { n += 2 }
            else { break }
        }
        return n
    }

    private static func stripBullet(_ line: String) -> String? {
        let t = line.drop(while: { $0 == " " || $0 == "\t" })
        for prefix in ["- ", "* ", "• "] {
            if t.hasPrefix(prefix) {
                return String(t.dropFirst(prefix.count))
            }
        }
        return nil
    }

    private static func stripOrdered(_ line: String) -> (String, String)? {
        let t = line.drop(while: { $0 == " " || $0 == "\t" })
        var idx = t.startIndex
        var digits = 0
        while idx < t.endIndex && t[idx].isNumber && digits < 3 {
            idx = t.index(after: idx)
            digits += 1
        }
        guard digits > 0, idx < t.endIndex, t[idx] == "." else { return nil }
        let afterDot = t.index(after: idx)
        guard afterDot < t.endIndex, t[afterDot] == " " else { return nil }
        let marker = String(t[..<afterDot])
        let rest = String(t[t.index(after: afterDot)...])
        return (marker, rest)
    }

    private static func renderBlock(
        _ text: String,
        font: NSFont,
        color: NSColor,
        style: Style,
        extraSpacingBefore: CGFloat
    ) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.lineSpacing = style.lineSpacing
        para.paragraphSpacing = style.paragraphSpacing
        para.paragraphSpacingBefore = extraSpacingBefore
        para.alignment = style.alignment
        return renderInline(text, baseFont: font, color: color, style: style, paragraphStyle: para)
    }

    private static func renderInline(
        _ text: String,
        baseFont: NSFont,
        color: NSColor,
        style: Style,
        alignment: NSTextAlignment? = nil,
        paragraphStyle: NSParagraphStyle? = nil
    ) -> NSAttributedString {
        let para: NSParagraphStyle
        if let p = paragraphStyle {
            para = p
        } else {
            let mp = NSMutableParagraphStyle()
            mp.lineSpacing = style.lineSpacing
            mp.alignment = alignment ?? style.alignment
            para = mp
        }
        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: color,
            .paragraphStyle: para,
        ]
        let boldFont = NSFont.systemFont(ofSize: baseFont.pointSize, weight: .bold)
        let italicDesc = baseFont.fontDescriptor.withSymbolicTraits(.italic)
        let italicFont = NSFont(descriptor: italicDesc, size: baseFont.pointSize) ?? baseFont
        let codeFont = NSFont.monospacedSystemFont(ofSize: max(10.5, baseFont.pointSize - 1.0), weight: .medium)

        let out = NSMutableAttributedString()
        let chars = Array(text)
        let n = chars.count
        var i = 0
        var plainBuf = ""

        func flushPlain() {
            if !plainBuf.isEmpty {
                out.append(NSAttributedString(string: plainBuf, attributes: baseAttrs))
                plainBuf.removeAll(keepingCapacity: true)
            }
        }

        while i < n {
            let ch = chars[i]
            // Inline code: `...`
            if ch == "`" {
                var j = i + 1
                while j < n && chars[j] != "`" { j += 1 }
                if j < n && j > i + 1 {
                    flushPlain()
                    let code = String(chars[(i + 1)..<j])
                    var attrs = baseAttrs
                    attrs[.font] = codeFont
                    attrs[.foregroundColor] = style.accentColor
                    attrs[.backgroundColor] = style.codeBgColor
                    out.append(NSAttributedString(string: " \(code) ", attributes: attrs))
                    i = j + 1
                    continue
                }
            }
            // Bold: **...**
            if ch == "*" && i + 1 < n && chars[i + 1] == "*" {
                var j = i + 2
                while j + 1 < n && !(chars[j] == "*" && chars[j + 1] == "*") { j += 1 }
                if j + 1 < n && j > i + 2 {
                    flushPlain()
                    let inner = String(chars[(i + 2)..<j])
                    var attrs = baseAttrs
                    attrs[.font] = boldFont
                    out.append(NSAttributedString(string: inner, attributes: attrs))
                    i = j + 2
                    continue
                }
            }
            // Strikethrough: ~~...~~
            if ch == "~" && i + 1 < n && chars[i + 1] == "~" {
                var j = i + 2
                while j + 1 < n && !(chars[j] == "~" && chars[j + 1] == "~") { j += 1 }
                if j + 1 < n && j > i + 2 {
                    flushPlain()
                    let inner = String(chars[(i + 2)..<j])
                    var attrs = baseAttrs
                    attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                    attrs[.foregroundColor] = style.hintColor
                    out.append(NSAttributedString(string: inner, attributes: attrs))
                    i = j + 2
                    continue
                }
            }
            // Markdown link: [label](url)
            if ch == "[" {
                var j = i + 1
                while j < n && chars[j] != "]" { j += 1 }
                if j + 2 < n && chars[j] == "]" && chars[j + 1] == "(" {
                    var k = j + 2
                    while k < n && chars[k] != ")" { k += 1 }
                    if k < n && j > i + 1 && k > j + 2 {
                        flushPlain()
                        let label = String(chars[(i + 1)..<j])
                        let urlStr = String(chars[(j + 2)..<k])
                        var attrs = baseAttrs
                        attrs[.foregroundColor] = style.accentColor
                        attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                        if let url = URL(string: urlStr),
                           let scheme = url.scheme?.lowercased(),
                           ["http", "https", "file"].contains(scheme) {
                            attrs[.link] = url
                        }
                        out.append(NSAttributedString(string: label, attributes: attrs))
                        i = k + 1
                        continue
                    }
                }
            }
            // Italic: *...* (single asterisk, non-space content)
            if ch == "*" && i + 1 < n && chars[i + 1] != " " && chars[i + 1] != "*" {
                var j = i + 1
                while j < n && chars[j] != "*" { j += 1 }
                if j < n && j > i + 1 && chars[j - 1] != " " {
                    flushPlain()
                    let inner = String(chars[(i + 1)..<j])
                    var attrs = baseAttrs
                    attrs[.font] = italicFont
                    out.append(NSAttributedString(string: inner, attributes: attrs))
                    i = j + 1
                    continue
                }
            }
            plainBuf.append(ch)
            i += 1
        }
        flushPlain()
        return out
    }
}
