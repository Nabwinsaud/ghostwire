import Foundation
import NIOCore
import NIOPosix
import NIOHTTP1

/// A request typed by hand: target plus raw HTTP text ("GET /path HTTP/1.1\nHeader: v\n\nbody").
public struct RawRequest: Sendable, Equatable {
    public var scheme: String
    public var host: String
    public var port: Int
    public var method: String
    public var uri: String
    public var headers: [Header]
    public var body: Data

    public enum ParseError: Error, CustomStringConvertible {
        case emptyRequest, badRequestLine(String), badTarget(String)
        public var description: String {
            switch self {
            case .emptyRequest: "The request is empty."
            case .badRequestLine(let l): "First line must look like \"GET /path HTTP/1.1\" — got \"\(l)\"."
            case .badTarget(let t): "Target must look like https://example.com — got \"\(t)\"."
            }
        }
    }

    /// Parses the editor text. Content-Length is recalculated so edited bodies stay valid.
    public static func parse(target: String, text: String) throws -> RawRequest {
        guard let url = URLComponents(string: target.trimmingCharacters(in: .whitespaces)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { throw ParseError.badTarget(target) }

        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let (headPart, bodyPart): (Substring, Substring) = {
            if let r = normalized.range(of: "\n\n") { return (normalized[..<r.lowerBound], normalized[r.upperBound...]) }
            return (normalized[...], "")
        }()
        var lines = headPart.split(separator: "\n", omittingEmptySubsequences: true)
        guard !lines.isEmpty else { throw ParseError.emptyRequest }
        let first = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: true)
        guard first.count >= 2 else { throw ParseError.badRequestLine(String(first.joined(separator: " "))) }

        var headers: [Header] = lines.compactMap { line in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            return Header(name: line[..<colon].trimmingCharacters(in: .whitespaces),
                          value: line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }
        let body = Data(bodyPart.utf8)
        let isLength = { (h: Header) in h.name.lowercased() == "content-length" }
        let chunked = headers.contains { $0.name.lowercased() == "transfer-encoding" }
        if headers.contains(where: isLength) || (!body.isEmpty && !chunked) {
            headers.removeAll(where: isLength)
            headers.append(Header(name: "Content-Length", value: "\(body.count)"))
        }
        if !headers.contains(where: { $0.name.lowercased() == "host" }) {
            headers.insert(Header(name: "Host", value: host), at: 0)
        }
        return RawRequest(scheme: scheme, host: host, port: url.port ?? (scheme == "https" ? 443 : 80),
                          method: String(first[0]).uppercased(), uri: String(first[1]), headers: headers, body: body)
    }
}

/// Sends hand-made requests and returns the result as a Flow (same shape as captured traffic).
public enum Replayer {
    public static func send(_ req: RawRequest, id: Int) async -> Flow {
        var flow = Flow(id: id, started: Date(), method: req.method, scheme: req.scheme, host: req.host, port: req.port,
                        path: req.uri, httpVersion: "HTTP/1.1", requestHeaders: req.headers, requestBody: req.body)
        var head = HTTPRequestHead(version: .http1_1, method: HTTPMethod(rawValue: req.method), uri: req.uri)
        for h in req.headers { head.headers.add(name: h.name, value: h.value) }

        let loop = MultiThreadedEventLoopGroup.singleton.next()
        let promise = loop.makePromise(of: (HTTPResponseHead, Data).self)
        let timeout = loop.scheduleTask(in: .seconds(30)) { promise.fail(ProxyError.timeout) }
        let collector = ReplayCollector(promise: promise)

        Upstream.connect(host: req.host, port: req.port, tls: req.scheme == "https", on: loop, handler: collector)
            .whenComplete { result in
                switch result {
                case .failure(let error): promise.fail(error)
                case .success(let ch):
                    promise.futureResult.whenComplete { _ in ch.close(promise: nil) }
                    ch.write(HTTPClientRequestPart.head(head), promise: nil)
                    if !req.body.isEmpty { ch.write(HTTPClientRequestPart.body(.byteBuffer(ByteBuffer(bytes: req.body))), promise: nil) }
                    ch.writeAndFlush(HTTPClientRequestPart.end(nil)).whenFailure { promise.fail($0) }
                }
            }

        do {
            let (rh, body) = try await promise.futureResult.get()
            timeout.cancel()
            flow.status = Int(rh.status.code)
            flow.reason = rh.status.reasonPhrase
            flow.responseHeaders = rh.headers.map { Header(name: $0.name, value: $0.value) }
            flow.responseBody = body
            flow.responseBytes = body.count
            let (decoded, note) = BodyDecoder.decode(body, contentEncoding: rh.headers.first(name: "Content-Encoding"))
            flow.displayBody = decoded
            if let note { flow.bodyNotes.append("decoded from \(note)") }
        } catch {
            timeout.cancel()
            flow.error = friendlyError(error)
        }
        flow.duration = Date().timeIntervalSince(flow.started)
        flow.isComplete = true
        return flow
    }
}

private final class ReplayCollector: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = HTTPClientResponsePart
    private let promise: EventLoopPromise<(HTTPResponseHead, Data)>
    private var head: HTTPResponseHead?
    private var body = Data()

    init(promise: EventLoopPromise<(HTTPResponseHead, Data)>) { self.promise = promise }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case .head(let h) where h.status.code >= 200: head = h
        case .head: break
        case .body(let b): if body.count < ProxyServer.captureLimit { body.append(contentsOf: b.readableBytesView) }
        case .end: if let head { promise.succeed((head, body)) }
        }
    }
    func errorCaught(context: ChannelHandlerContext, error: Error) { promise.fail(error); context.close(promise: nil) }
    func channelInactive(context: ChannelHandlerContext) { promise.fail(ProxyError.connectionClosed) }
}
