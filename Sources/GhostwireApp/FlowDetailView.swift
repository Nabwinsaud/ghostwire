import SwiftUI
import GhostwireCore

struct FlowDetailView: View {
    let flow: Flow
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HSplitView {
                MessagePane(title: "Request", mime: header("content-type", in: flow.requestHeaders),
                            head: flow.rawRequest, headers: flow.requestHeaders, payload: flow.requestBody,
                            isResponse: false, query: flow.queryRows, cookies: flow.requestCookieRows)
                    .id("req-\(flow.id)") // each request starts on its own sensible tab
                    .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
                MessagePane(title: "Response", mime: flow.mimeType,
                            head: flow.rawResponseHead, headers: flow.responseHeaders, payload: flow.displayBody,
                            isResponse: true, cookies: flow.responseCookieRows)
                    .id("res-\(flow.id)-\(flow.isComplete)")
                    .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func header(_ name: String, in headers: [Header]) -> String {
        headers.first { $0.name.lowercased() == name }?.value.lowercased() ?? ""
    }

    private var statusLine: String {
        guard let status = flow.status else { return "Failed" }
        return "\(status) \(flow.reason)" // the server's own words, e.g. "200 OK"
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(flow.method)
                    .font(Theme.bodyMedium.monospaced())
                    .foregroundStyle(methodColor(flow.method))
                Text(flow.url)
                    .font(Theme.body)
                    .lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(flow.url)
                Spacer(minLength: 16)
                Text(statusLine)
                    .font(Theme.bodyMedium)
                    .foregroundStyle(statusColor(flow.status))
                    .help(Learn.status(flow.status))
                Text("·").foregroundStyle(.tertiary)
                Text(flow.durationText).monospacedDigit().foregroundStyle(.secondary)
                if flow.responseBytes > 0 {
                    Text("·").foregroundStyle(.tertiary)
                    Text(flow.sizeText).monospacedDigit().foregroundStyle(.secondary)
                }
                Button { model.openReplay(flow) } label: {
                    Label("Replay", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered).controlSize(.small)
                .help("Resend this request and edit it (⌘R)")
                .padding(.leading, 8)
                HStack(spacing: 2) {
                    IconButton(icon: "link", help: "Copy URL") { copyToPasteboard(flow.url) }
                    IconButton(icon: "terminal", help: "Copy as cURL") { copyToPasteboard(flow.curlCommand) }
                }
                .padding(.leading, 8)
            }
            .font(Theme.body)

            if !flow.isComplete {
                Text("Receiving… \(flow.sizeText) so far").font(Theme.small).foregroundStyle(.secondary)
            }
            if !flow.bodyNotes.isEmpty {
                Text("Body " + flow.bodyNotes.joined(separator: " · ")).font(Theme.small).foregroundStyle(.secondary)
            }
            if let error = flow.error {
                Text(error).font(Theme.small).foregroundStyle(.red).textSelection(.enabled).lineLimit(2)
            } else if model.learnMode {
                Text("\(Learn.method(flow.method)) \(Learn.status(flow.status))")
                    .font(Theme.small).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.horizontal, Theme.pad).padding(.vertical, 8)
    }
}

private struct IconButton: View {
    let icon: String
    let help: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 22, height: 20)
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}

/// One key/value row: headers, query parameters and cookies all use the same table.
struct KV: Identifiable {
    let id: Int
    let name: String
    let value: String
    var note = ""
}

enum PaneTab: String, Hashable {
    case headers = "Headers", query = "Query", cookies = "Cookies", body = "Body", raw = "Raw"
}

extension Flow {
    var queryRows: [KV] {
        (URLComponents(string: url)?.queryItems ?? []).enumerated().map { KV(id: $0, name: $1.name, value: $1.value ?? "") }
    }

    var requestCookieRows: [KV] {
        requestHeaders.filter { $0.name.lowercased() == "cookie" }
            .flatMap { $0.value.split(separator: ";") }
            .enumerated().map { i, pair in
                let kv = pair.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                return KV(id: i, name: kv.first ?? "", value: kv.count > 1 ? kv[1] : "")
            }
    }

    /// Set-Cookie: name=value; attributes…  → attributes go in the note column.
    var responseCookieRows: [KV] {
        responseHeaders.filter { $0.name.lowercased() == "set-cookie" }.enumerated().map { i, h in
            let parts = h.value.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            let kv = (parts.first ?? "").split(separator: "=", maxSplits: 1).map(String.init)
            return KV(id: i, name: kv.first ?? "", value: kv.count > 1 ? kv[1] : "",
                      note: parts.dropFirst().joined(separator: "; "))
        }
    }
}

struct MessagePane: View {
    let title: String
    let mime: String
    let head: String
    let headers: [Header]
    let payload: Data
    let isResponse: Bool
    var query: [KV] = []
    var cookies: [KV] = []
    @State private var chosenTab: PaneTab?
    @Environment(AppModel.self) private var model

    private var tabs: [PaneTab] { isResponse ? [.headers, .cookies, .body, .raw] : [.headers, .query, .cookies, .body, .raw] }
    private var tab: PaneTab { chosenTab ?? (payload.isEmpty ? .headers : .body) }

    private func count(_ t: PaneTab) -> Int {
        switch t {
        case .headers: headers.count
        case .query: query.count
        case .cookies: cookies.count
        case .body, .raw: 0
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 16) {
                Text(title).font(Theme.smallBold).padding(.bottom, 7)
                ForEach(tabs, id: \.self) { t in
                    TabButton(title: t.rawValue, count: count(t), active: t == tab) { chosenTab = t }
                }
                Spacer()
            }
            .padding(.horizontal, Theme.pad)
            .frame(height: Theme.barHeight, alignment: .bottom)
            Divider()
            switch tab {
            case .headers:
                kvTable(headers.enumerated().map { KV(id: $0, name: $1.name, value: $1.value, note: Learn.header($1.name) ?? "") },
                        noteTitle: "Meaning", showNotes: model.learnMode, empty: "No headers")
                    .overlay(alignment: .bottom) { securityFooter }
            case .query:
                kvTable(query, noteTitle: "", showNotes: false, empty: "No query parameters")
            case .cookies:
                kvTable(cookies, noteTitle: "Attributes", showNotes: isResponse, empty: "No cookies")
            case .body:
                bodyView
            case .raw:
                codeScroll(Text(highlightHead(head)) + Text("\n" + BodyText.render(payload, pretty: false)))
            }
        }
    }

    // MARK: Body

    @ViewBuilder private var bodyView: some View {
        if head.isEmpty {
            Quiet(text: "No response")
        } else if payload.isEmpty {
            Quiet(text: "No body")
        } else {
            let text = BodyText.render(payload, pretty: true)
            let kind = Syntax.kind(mime: mime, text: text)
            codeScroll(Text(Syntax.highlight(kind == .html ? Syntax.formatHTML(text) : text, kind: kind)))
        }
    }

    private func codeScroll(_ text: Text) -> some View {
        ScrollView {
            text.font(Theme.code)
                .lineSpacing(2)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.pad)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    // MARK: Key/value tables

    @ViewBuilder
    private func kvTable(_ rows: [KV], noteTitle: String, showNotes: Bool, empty: String) -> some View {
        if rows.isEmpty {
            Quiet(text: empty)
        } else {
            Table(rows) {
                TableColumn("Name") { r in
                    Text(r.name).font(Theme.code).foregroundStyle(.secondary).help(r.note)
                }
                .width(min: 80, ideal: 150, max: 260)
                TableColumn("Value") { r in
                    Text(r.value).font(Theme.code).lineLimit(1).truncationMode(.middle).help(r.value)
                }
                .width(min: 120, ideal: 320)
                TableColumn(showNotes ? noteTitle : "") { r in
                    if showNotes { Text(r.note).font(Theme.small).foregroundStyle(.tertiary).lineLimit(1).help(r.note) }
                }
                .width(min: showNotes ? 100 : 0, ideal: showNotes ? 260 : 0, max: showNotes ? .infinity : 0)
            }
            .contextMenu(forSelectionType: KV.ID.self) { ids in
                let picked = rows.filter { ids.contains($0.id) }
                Button("Copy") { copyToPasteboard(picked.map { "\($0.name): \($0.value)" }.joined(separator: "\n")) }
                Button("Copy Value") { copyToPasteboard(picked.map(\.value).joined(separator: "\n")) }
            }
        }
    }

    @ViewBuilder private var securityFooter: some View {
        let names = Set(headers.map { $0.name.lowercased() })
        let missing = Learn.securityHeaders.filter { !names.contains($0.0.lowercased()) }
        if isResponse && model.learnMode && !headers.isEmpty && !missing.isEmpty {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("Missing: " + missing.map(\.0).joined(separator: ", ")).foregroundStyle(.secondary)
                Spacer()
            }
            .font(Theme.small)
            .padding(.horizontal, Theme.pad).frame(height: 24)
            .background(.bar)
            .help(missing.map { "\($0.0): \($0.1)" }.joined(separator: "\n"))
        }
    }

    /// Bold first line, dim header names.
    private func highlightHead(_ head: String) -> AttributedString {
        var out = AttributedString()
        for (i, line) in head.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if i == 0 {
                var a = AttributedString(line + "\n"); a.font = Theme.codeBold
                out += a
            } else if let colon = line.firstIndex(of: ":") {
                var n = AttributedString(line[..<colon]); n.foregroundColor = .secondary
                out += n + AttributedString(line[colon...] + "\n")
            } else {
                out += AttributedString(line + "\n")
            }
        }
        return out
    }
}

/// Text tab with an underline and an optional count — compact, no chrome.
private struct TabButton: View {
    let title: String
    let count: Int
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                HStack(spacing: 4) {
                    Text(title)
                    if count > 0 { Text("\(count)").foregroundStyle(.tertiary).monospacedDigit() }
                }
                .font(active ? Theme.smallBold : Theme.small)
                .foregroundStyle(active ? .primary : .secondary)
                Rectangle().fill(active ? Color.accentColor : .clear).frame(height: 2)
            }
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct Quiet: View {
    let text: String
    var body: some View {
        Text(text).font(Theme.small).foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
    }
}

enum BodyText {
    // shortcut: SwiftUI Text gets slow on huge strings; switch to an NSTextView for big bodies later.
    static let limit = 200_000

    static func render(_ data: Data, pretty: Bool) -> String {
        if data.isEmpty { return "" }
        if data.prefix(4096).contains(0) {
            return "‹binary data, \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))›"
        }
        if pretty, data.count < 5_000_000,
           let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
           let p = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]) {
            return clip(String(decoding: p, as: UTF8.self))
        }
        return clip(String(decoding: data, as: UTF8.self))
    }

    private static func clip(_ s: String) -> String {
        s.utf8.count <= limit ? s : String(s.prefix(limit)) + "\n\n‹… truncated, showing first \(limit / 1000) KB›"
    }
}
