import SwiftUI
import GhostwireCore

extension Flow {
    /// e.g. "application/json"
    var mimeType: String {
        let ct = responseHeaders.first { $0.name.lowercased() == "content-type" }?.value ?? ""
        return (ct.split(separator: ";").first.map(String.init) ?? "").trimmingCharacters(in: .whitespaces).lowercased()
    }
    /// e.g. "json"
    var contentType: String { mimeType.split(separator: "/").last.map(String.init) ?? "" }

    /// The request as a curl command you can paste in Terminal.
    var curlCommand: String {
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        var parts = ["curl", "-X", method, q(url)]
        for h in requestHeaders where !["host", "content-length", "connection", "proxy-connection"].contains(h.name.lowercased()) {
            parts += ["-H", q("\(h.name): \(h.value)")]
        }
        if !requestBody.isEmpty { parts += ["--data-binary", q(String(decoding: requestBody, as: UTF8.self))] }
        return parts.joined(separator: " ")
    }
    /// Bytes as sent over the wire (compressed size if compressed).
    var sizeText: String {
        responseBytes == 0 ? "—" : ByteCountFormatter.string(fromByteCount: Int64(responseBytes), countStyle: .file)
    }
    var statusSort: Int { status ?? 0 }
    var responseSize: Int { responseBytes }
    var statusText: String { status.map(String.init) ?? "Failed" }
    var durationText: String { isComplete ? "\(Int(duration * 1000)) ms" : "…" }
}

func methodColor(_ m: String) -> Color {
    switch m {
    case "GET": .blue
    case "POST": .green
    case "PUT": .orange
    case "PATCH": .purple
    case "DELETE": .red
    default: .gray
    }
}

func statusColor(_ code: Int?) -> Color {
    switch code {
    case .some(200..<300): .green
    case .some(300..<400): .teal
    case .some(400..<500): .orange
    default: .red
    }
}

func copyToPasteboard(_ s: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s, forType: .string)
}
