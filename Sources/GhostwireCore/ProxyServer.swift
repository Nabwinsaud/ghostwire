import Foundation
import NIOCore
import NIOPosix
import NIOHTTP1
import NIOSSL
import NIOConcurrencyHelpers

/// An intercepting HTTP/HTTPS proxy.
/// HOW IT WORKS:
///  - Plain HTTP: the browser sends "GET http://site/path". We forward it and record both sides.
///  - HTTPS: the browser sends "CONNECT site:443". We answer "200", then pretend to be the site
///    using a certificate from our CA, decrypt the request, and forward it over a real TLS connection.
public final class ProxyServer: @unchecked Sendable {
    public let ca: CertificateAuthority
    let group = MultiThreadedEventLoopGroup(numberOfThreads: System.coreCount)
    let onFlow: @Sendable (Flow) -> Void
    private let ids = NIOLockedValueBox(0)
    private var channel: Channel?

    public init(ca: CertificateAuthority, onFlow: @escaping @Sendable (Flow) -> Void) {
        self.ca = ca
        self.onFlow = onFlow
    }

    /// Starts listening on localhost. Pass port 0 to pick a free port. Returns the bound port.
    @discardableResult
    public func start(port: Int) async throws -> Int {
        let ch = try await ServerBootstrap(group: group)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { [self] ch in
                ch.pipeline.addHandler(ConnectSniffer(server: self))
            }
            .bind(host: "127.0.0.1", port: port).get()
        channel = ch
        return ch.localAddress?.port ?? port
    }

    /// Stops listening and frees the worker threads. Create a new ProxyServer to start again.
    public func stop() async {
        try? await channel?.close().get()
        channel = nil
        try? await group.shutdownGracefully()
    }

    func nextID() -> Int { ids.withLockedValue { $0 += 1; return $0 } }

    /// How much of each response body is kept for the inspector. Everything is still forwarded.
    public static let captureLimit = 32 << 20
}

/// First handler on every connection: decides between plain HTTP and an HTTPS CONNECT tunnel,
/// sets up the right pipeline, then removes itself.
final class ConnectSniffer: ChannelInboundHandler, RemovableChannelHandler {
    typealias InboundIn = ByteBuffer
    typealias InboundOut = ByteBuffer
    typealias OutboundOut = ByteBuffer
    private let server: ProxyServer
    private var buffer: ByteBuffer?
    private let connect = Array("CONNECT ".utf8)

    init(server: ProxyServer) { self.server = server }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var incoming = unwrapInboundIn(data)
        if buffer == nil { buffer = incoming } else { buffer!.writeBuffer(&incoming) }
        let bytes = buffer!.readableBytesView

        if bytes.count < connect.count && connect.starts(with: bytes) { return } // need more bytes
        guard bytes.starts(with: connect) else { return switchToHTTP(context: context, tls: nil) }
        guard let end = bytes.firstRange(of: [13, 10, 13, 10]) else {
            if bytes.count > 16_384 { context.close(promise: nil) }
            return
        }
        // "CONNECT host:port HTTP/1.1"
        let line = String(decoding: bytes[bytes.startIndex..<end.lowerBound], as: UTF8.self)
            .split(separator: "\r\n").first ?? ""
        let target = line.split(separator: " ").dropFirst().first.map(String.init) ?? ""
        guard let colon = target.lastIndex(of: ":"), let port = Int(target[target.index(after: colon)...]) else {
            return context.close(promise: nil)
        }
        let host = String(target[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        buffer!.moveReaderIndex(forwardBy: end.upperBound - bytes.startIndex)

        context.writeAndFlush(wrapOutboundOut(ByteBuffer(string: "HTTP/1.1 200 Connection Established\r\n\r\n")),
                              promise: nil)
        switchToHTTP(context: context, tls: (host, port))
    }

    private func switchToHTTP(context: ChannelHandlerContext, tls: (host: String, port: Int)?) {
        do {
            let ops = context.pipeline.syncOperations
            if let tls {
                try ops.addHandler(NIOSSLServerHandler(context: server.ca.serverContext(for: tls.host)))
            }
            try ops.configureHTTPServerPipeline()
            try ops.addHandler(NIOHTTPServerRequestAggregator(maxContentLength: 64 << 20))
            try ops.addHandler(ProxyHandler(server: server, tlsTarget: tls))
        } catch {
            return context.close(promise: nil)
        }
        if let buffer, buffer.readableBytes > 0 { context.fireChannelRead(wrapInboundOut(buffer)) }
        buffer = nil
        context.pipeline.syncOperations.removeHandler(context: context, promise: nil)
    }
}

/// Receives each browser request, forwards it upstream *unchanged*, and streams the response back
/// part by part as it arrives (video, downloads and live updates work; no size limit).
final class ProxyHandler: ChannelInboundHandler {
    typealias InboundIn = NIOHTTPServerRequestFull
    typealias OutboundOut = HTTPServerResponsePart
    private let server: ProxyServer
    private let tlsTarget: (host: String, port: Int)?
    private var upstream: Channel?

    init(server: ProxyServer, tlsTarget: (host: String, port: Int)?) {
        self.server = server
        self.tlsTarget = tlsTarget
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        // shortcut: request bodies are still collected in full before sending (fine below 64 MB); stream uploads later.
        let req = unwrapInboundIn(data)
        var head = req.head
        let scheme: String, host: String, port: Int

        if let t = tlsTarget {
            (scheme, host, port) = ("https", t.host, t.port)
        } else {
            guard let u = URLComponents(string: head.uri), u.scheme == "http", let h = u.host else {
                return Self.reply(context: context, status: .badRequest,
                                  text: "Ghostwire is a proxy. Point your browser's HTTP proxy at it instead of opening it directly.\n")
            }
            (scheme, host, port) = ("http", h, u.port ?? 80)
            head.uri = (u.percentEncodedPath.isEmpty ? "/" : u.percentEncodedPath)
                + (u.percentEncodedQuery.map { "?" + $0 } ?? "")
            head.headers.remove(name: "Proxy-Connection") // hop-by-hop header meant for us, not the server
        }

        let flow = Flow(
            id: server.nextID(), started: Date(), method: head.method.rawValue, scheme: scheme,
            host: host, port: port, path: head.uri,
            httpVersion: "HTTP/\(head.version.major).\(head.version.minor)",
            requestHeaders: head.headers.map { Header(name: $0.name, value: $0.value) },
            requestBody: req.body.map { Data($0.readableBytesView) } ?? Data()
        )
        let relay = ResponseRelay(server: server, client: context, flow: flow, clientKeepAlive: head.isKeepAlive)

        Upstream.connect(host: host, port: port, tls: scheme == "https", on: context.eventLoop, handler: relay)
            .whenComplete { result in
                switch result {
                case .failure(let error):
                    relay.fail(error)
                case .success(let ch):
                    self.upstream = ch
                    ch.write(HTTPClientRequestPart.head(head), promise: nil)
                    if let body = req.body, body.readableBytes > 0 {
                        ch.write(HTTPClientRequestPart.body(.byteBuffer(body)), promise: nil)
                    }
                    ch.writeAndFlush(HTTPClientRequestPart.end(nil)).whenFailure { relay.fail($0) }
                }
            }
    }

    /// Backpressure: when the browser catches up, let the server send again.
    func channelWritabilityChanged(context: ChannelHandlerContext) {
        if context.channel.isWritable { upstream?.setOption(ChannelOptions.autoRead, value: true).whenFailure { _ in } }
        context.fireChannelWritabilityChanged()
    }

    func channelInactive(context: ChannelHandlerContext) {
        upstream?.close(promise: nil) // browser left: stop downloading
        context.fireChannelInactive()
    }

    static func reply(context: ChannelHandlerContext, status: HTTPResponseStatus, text: String) {
        var headers = HTTPHeaders()
        headers.add(name: "Content-Type", value: "text/plain; charset=utf-8")
        headers.add(name: "Content-Length", value: "\(text.utf8.count)")
        headers.add(name: "Connection", value: "close")
        context.write(NIOAny(HTTPServerResponsePart.head(HTTPResponseHead(version: .http1_1, status: status, headers: headers))), promise: nil)
        context.write(NIOAny(HTTPServerResponsePart.body(.byteBuffer(ByteBuffer(string: text)))), promise: nil)
        context.writeAndFlush(NIOAny(HTTPServerResponsePart.end(nil))).whenComplete { _ in context.close(promise: nil) }
    }
}

/// Sits on the upstream connection: forwards each response part to the browser the moment it arrives,
/// keeps a capped copy for the inspector, and reports the Flow (once at the headers, again when done).
final class ResponseRelay: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = HTTPClientResponsePart

    private let server: ProxyServer
    private let client: ChannelHandlerContext
    private var flow: Flow
    private let clientKeepAlive: Bool
    private var captured = Data()
    private var headSent = false
    private var closeClientAfter = false
    private var done = false

    init(server: ProxyServer, client: ChannelHandlerContext, flow: Flow, clientKeepAlive: Bool) {
        self.server = server
        self.client = client
        self.flow = flow
        self.clientKeepAlive = clientKeepAlive
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case .head(let head):
            guard head.status.code >= 200 else { return } // 1xx interim responses: wait for the real one
            headSent = true
            closeClientAfter = !clientKeepAlive || !head.isKeepAlive
            flow.status = Int(head.status.code)
            flow.reason = head.status.reasonPhrase
            flow.responseHeaders = head.headers.map { Header(name: $0.name, value: $0.value) }
            flow.duration = Date().timeIntervalSince(flow.started)
            client.writeAndFlush(NIOAny(HTTPServerResponsePart.head(head)), promise: nil)
            server.onFlow(flow) // show it now; long streams would otherwise stay invisible

        case .body(let buffer):
            flow.responseBytes += buffer.readableBytes
            if captured.count < ProxyServer.captureLimit {
                captured.append(contentsOf: buffer.readableBytesView.prefix(ProxyServer.captureLimit - captured.count))
            }
            client.writeAndFlush(NIOAny(HTTPServerResponsePart.body(.byteBuffer(buffer))), promise: nil)
            // Backpressure: browser is slower than the server, so pause reading until it catches up.
            if !client.channel.isWritable { context.channel.setOption(ChannelOptions.autoRead, value: false).whenFailure { _ in } }

        case .end(let trailers):
            let close = closeClientAfter
            let client = client
            client.writeAndFlush(NIOAny(HTTPServerResponsePart.end(trailers))).whenComplete { _ in
                if close { client.close(promise: nil) }
            }
            finish(error: nil)
            context.close(promise: nil)
        }
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        fail(error)
        context.close(promise: nil)
    }

    func channelInactive(context: ChannelHandlerContext) {
        fail(ProxyError.connectionClosed) // no-op if the response already finished
    }

    /// Connection failed, or broke mid-response. Must run on the client's event loop.
    func fail(_ error: Error) {
        guard !done else { return }
        if headSent {
            client.close(promise: nil) // can't send an error page mid-body: cut the connection
        } else {
            ProxyHandler.reply(context: client, status: .badGateway, text: "Ghostwire: \(friendlyError(error))\n")
        }
        finish(error: error)
    }

    private func finish(error: Error?) {
        guard !done else { return }
        done = true
        flow.duration = Date().timeIntervalSince(flow.started)
        flow.isComplete = true
        if let error { flow.error = friendlyError(error) }
        flow.responseBody = captured
        let encoding = flow.responseHeaders.first { $0.name.lowercased() == "content-encoding" }?.value
        let (body, note) = BodyDecoder.decode(captured, contentEncoding: encoding)
        flow.displayBody = body
        if let note { flow.bodyNotes.append("decoded from \(note)") }
        if flow.responseBytes > captured.count {
            let f = { (n: Int) in ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }
            flow.bodyNotes.append("first \(f(captured.count)) of \(f(flow.responseBytes)) kept")
        }
        server.onFlow(flow)
    }
}

/// Turns NIO's long connection errors into one short line a person can act on.
func friendlyError(_ error: Error) -> String {
    let text = "\(error)"
    if text.contains("0.0.0.0") || text.contains("[IPv6]") && text.contains(":::") {
        return "Blocked: this host resolves to 0.0.0.0 (a DNS or ad blocker on your Mac)"
    }
    if text.contains("Connection refused") { return "Connection refused by the server" }
    if text.contains("NXDOMAIN") || text.contains("nodename nor servname") || text.contains("DNS") {
        return "Host not found (DNS lookup failed)"
    }
    if text.contains("timed out") || text.contains("timeout") || error is ProxyError { return "\(error)" }
    if text.contains("certificate") || text.contains("handshake") { return "TLS handshake with the server failed" }
    return text.count > 160 ? String(text.prefix(160)) + "…" : text
}
