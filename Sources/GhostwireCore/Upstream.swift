import Foundation
import NIOCore
import NIOPosix
import NIOHTTP1
import NIOSSL

public enum ProxyError: Error, CustomStringConvertible {
    case timeout, connectionClosed
    public var description: String {
        switch self {
        case .timeout: "Upstream timed out"
        case .connectionClosed: "Upstream closed the connection before finishing the response"
        }
    }
}

/// Opens connections to real servers. Raw NIO (not URLSession) so requests go out exactly as written.
enum Upstream {
    static let tlsContext: NIOSSLContext = {
        var c = TLSConfiguration.makeClientConfiguration()
        // Test targets often use self-signed certs; a testing proxy must still reach them (Burp does the same).
        c.certificateVerification = .none
        c.applicationProtocols = ["http/1.1"]
        return try! NIOSSLContext(configuration: c)
    }()

    /// Connects on `loop` (the browser connection's own loop, so no thread hopping) with HTTP client
    /// handlers, then `handler` receiving the response parts as they stream in.
    static func connect(host: String, port: Int, tls: Bool, on loop: EventLoop,
                        handler: ChannelHandler & Sendable) -> EventLoopFuture<Channel> {
        ClientBootstrap(group: loop)
            .connectTimeout(.seconds(10))
            .channelInitializer { ch in
                do {
                    let ops = ch.pipeline.syncOperations
                    if tls {
                        let isIP = host.allSatisfy { $0.isNumber || $0 == "." || $0 == ":" }
                        try ops.addHandler(NIOSSLClientHandler(context: tlsContext, serverHostname: isIP ? nil : host))
                    }
                    try ops.addHTTPClientHandlers()
                    try ops.addHandler(handler)
                    return ch.eventLoop.makeSucceededVoidFuture()
                } catch {
                    return ch.eventLoop.makeFailedFuture(error)
                }
            }
            .connect(host: host, port: port)
    }
}
