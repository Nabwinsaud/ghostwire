import AppKit
import SwiftUI

/// Pretty-printing and colouring for bodies shown in the Pretty tab.
enum Syntax {
    enum Kind { case json, html, plain }

    static func kind(mime: String, text: String) -> Kind {
        if mime.contains("json") { return .json }
        if mime.contains("html") || mime.contains("xml") { return .html }
        let t = text.drop { $0.isWhitespace }
        if t.hasPrefix("{") || t.hasPrefix("[") { return .json }
        if t.hasPrefix("<") { return .html }
        return .plain
    }

    /// Puts each HTML/XML tag on its own line with indentation. Script/style contents are left as-is.
    static func formatHTML(_ s: String) -> String {
        let void: Set = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr", "!doctype"]
        var out = "", depth = 0, i = s.startIndex
        func line(_ t: Substring) {
            let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { out += String(repeating: "  ", count: max(depth, 0)) + trimmed + "\n" }
        }
        while i < s.endIndex {
            guard let open = s[i...].firstIndex(of: "<") else { line(s[i...]); break }
            line(s[i..<open])
            guard let close = s[open...].firstIndex(of: ">") else { line(s[open...]); break }
            let tag = s[open...close]
            let name = tag.dropFirst().prefix { !$0.isWhitespace && $0 != ">" && $0 != "/" }.lowercased()
            if tag.hasPrefix("</") {
                depth -= 1; line(tag)
            } else {
                line(tag)
                let selfClosing = tag.hasSuffix("/>") || void.contains(name) || tag.hasPrefix("<!") || tag.hasPrefix("<?")
                if name == "script" || name == "style", let end = s[close...].range(of: "</\(name)", options: .caseInsensitive) {
                    depth += 1; line(s[s.index(after: close)..<end.lowerBound]); depth -= 1
                    i = end.lowerBound; continue
                }
                if !selfClosing { depth += 1 }
            }
            i = s.index(after: close)
        }
        return out
    }

    // shortcut: regex colouring is skipped above this size to keep the UI fast; add a real highlighter later.
    static let highlightLimit = 150_000

    static func highlight(_ text: String, kind: Kind) -> AttributedString {
        let ns = NSMutableAttributedString(string: text, attributes: [.foregroundColor: NSColor.labelColor])
        guard text.utf16.count <= highlightLimit else { return AttributedString(ns) }
        func paint(_ pattern: String, _ color: NSColor, group: Int = 0) {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return }
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                ns.addAttribute(.foregroundColor, value: color, range: m.range(at: group))
            }
        }
        switch kind {
        case .json:
            // Later paints win: numbers/keywords first, then strings over them, then keys.
            paint(#"(?<![\w"])-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?(?![\w"])"#, .systemOrange) // numbers
            paint(#"\b(?:true|false|null)\b"#, .systemPurple)
            paint(#""(?:[^"\\]|\\.)*""#, .systemGreen)                      // strings
            paint(#"("(?:[^"\\]|\\.)*")\s*:"#, .systemBlue, group: 1)       // keys
        case .html:
            paint(#"<[^>]+>"#, .systemPink)                                  // tags
            paint(#"\s([\w:-]+)="#, .systemOrange, group: 1)                  // attribute names
            paint(#"="[^"]*""#, .systemGreen)                                // attribute values
            paint(#"<!--.*?-->"#, .secondaryLabelColor)
        case .plain:
            break
        }
        return AttributedString(ns)
    }
}
