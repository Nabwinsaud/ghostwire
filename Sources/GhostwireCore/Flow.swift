import Foundation

public struct Header: Hashable, Sendable {
    public let name: String
    public let value: String
}

/// One request/response pair that went through the proxy.
public struct Flow: Identifiable, Sendable {
    public let id: Int
    public let started: Date
    public let method: String
    public let scheme: String
    public let host: String
    public let port: Int
    public let path: String
    public let httpVersion: String
    public let requestHeaders: [Header]
    public let requestBody: Data

    public var status: Int?
    public var reason: String = ""
    public var responseHeaders: [Header] = []
    /// Response body exactly as it came over the wire (possibly compressed), capped at `ProxyServer.captureLimit`.
    public var responseBody = Data()
    /// The same body decoded for reading (gzip/deflate/br removed). Display only.
    public var displayBody = Data()
    /// e.g. "gzip", or "first 32 MB of 120 MB kept".
    public var bodyNotes: [String] = []
    /// Total bytes the server sent, even beyond what was kept.
    public var responseBytes = 0
    /// False while the response is still streaming.
    public var isComplete = false
    public var duration: TimeInterval = 0
    public var error: String?

    public var url: String {
        let defaultPort = (scheme == "https" && port == 443) || (scheme == "http" && port == 80)
        return "\(scheme)://\(host)\(defaultPort ? "" : ":\(port)")\(path)"
    }

    public var rawRequest: String {
        var s = "\(method) \(path) \(httpVersion)\n"
        for h in requestHeaders { s += "\(h.name): \(h.value)\n" }
        return s
    }

    public var rawResponseHead: String {
        guard let status else { return error ?? "" }
        var s = "\(httpVersion) \(status) \(reason)\n"
        for h in responseHeaders { s += "\(h.name): \(h.value)\n" }
        return s
    }
}
