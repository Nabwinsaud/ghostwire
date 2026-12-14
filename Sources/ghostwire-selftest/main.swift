// End-to-end check of the proxy core: real curl traffic over HTTP and HTTPS. Needs internet.
// Run: swift run ghostwire-selftest
import Foundation
import NIOConcurrencyHelpers
import GhostwireCore

var failures = 0
func check(_ ok: Bool, _ what: String, _ detail: @autoclosure () -> String = "") {
    print(ok ? "  ✅ \(what)" : "  ❌ \(what) \(detail())")
    if !ok { failures += 1 }
}

func curl(_ args: [String]) throws -> (code: Int32, out: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
    p.arguments = ["-sS", "--max-time", "20"] + args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    try p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ghostwire-selftest-\(UUID().uuidString)")
defer { try? FileManager.default.removeItem(at: dir) }

print("Certificate authority")
let ca = try CertificateAuthority(directory: dir)
check(try CertificateAuthority(directory: dir).certPEM == ca.certPEM, "CA is reused on restart, not regenerated")
let perms = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("ca-key.pem").path)[.posixPermissions] as? Int
check(perms == 0o600, "CA private key is only readable by you (0600)", "got \(String(perms ?? 0, radix: 8))")
check((try? ca.serverContext(for: "127.0.0.1")) != nil, "can sign a certificate for an IP address")

print("Proxy")
let flows = NIOLockedValueBox<[Flow]>([])
let proxy = ProxyServer(ca: ca) { flow in
    flows.withLockedValue { all in
        if let i = all.lastIndex(where: { $0.id == flow.id }) { all[i] = flow } else { all.append(flow) }
    }
}
let port = try await proxy.start(port: 0)
let proxyArg = "http://127.0.0.1:\(port)"

let http = try curl(["-x", proxyArg, "http://example.com/"])
check(http.code == 0 && http.out.contains("Example Domain"), "plain HTTP goes through", http.out)

// --cacert: trust only our CA. Success proves the fake certificate is valid for the host.
let https = try curl(["-x", proxyArg, "--cacert", ca.certURL.path, "https://example.com/?q=1"])
check(https.code == 0 && https.out.contains("Example Domain"), "HTTPS is decrypted with our CA", https.out)

let post = try curl(["-x", proxyArg, "--cacert", ca.certURL.path, "-d", "user=alice", "https://httpbin.org/post"])
check(post.out.contains("alice"), "POST body reaches the server", post.out)

let bad = try curl(["-x", proxyArg, "http://no-such-host.invalid/"])
check(bad.out.contains("Ghostwire:"), "unreachable host returns a 502 instead of hanging", bad.out)

print("Untouched traffic & decoding")
let headersEcho = try curl(["-x", proxyArg, "--cacert", ca.certURL.path, "--compressed", "https://httpbin.org/headers"])
check(headersEcho.out.contains("Accept-Encoding"), "Accept-Encoding reaches the server unchanged", headersEcho.out)
for enc in ["gzip", "deflate"] {
    let r = try curl(["-x", proxyArg, "--cacert", ca.certURL.path, "--compressed", "https://httpbin.org/\(enc)"])
    check(r.code == 0 && r.out.contains("\"\(enc == "brotli" ? "brotli" : enc == "gzip" ? "gzipped" : "deflated")\": true"),
          "browser still receives the original \(enc) body", r.out)
}

// macOS curl can't decode brotli, so ask for it raw: the body must arrive still compressed (not JSON).
let brRaw = try curl(["-x", proxyArg, "--cacert", ca.certURL.path, "-H", "Accept-Encoding: br", "https://httpbin.org/brotli"])
check(brRaw.code == 0 && !brRaw.out.contains("\"brotli\""), "brotli body is forwarded still compressed (untouched)")

print("Streaming")
// drip sends 4 bytes over 4 s. Buffering would delay the first byte until the end.
let drip = try curl(["-x", proxyArg, "--cacert", ca.certURL.path, "-o", "/dev/null", "-w", "%{time_starttransfer} %{time_total}",
                     "https://httpbin.org/drip?duration=4&numbytes=4&delay=0"])
let times = drip.out.split(separator: " ").compactMap { Double($0) }
check(times.count == 2 && times[1] - times[0] > 2.0,
      "first bytes arrive before the response ends (streamed, not buffered)", drip.out)
// 70 MB is above the old 64 MB limit.
let big = try curl(["-x", proxyArg, "--cacert", ca.certURL.path, "-o", "/dev/null", "-w", "%{size_download}", "--max-time", "120",
                    "https://speed.cloudflare.com/__down?bytes=70000000"])
check(big.out == "70000000", "70 MB download passes through completely", big.out)

try await Task.sleep(for: .milliseconds(300))
let recorded = flows.withLockedValue { $0 }
let gz = recorded.first { $0.path == "/gzip" }
check(gz.map { String(decoding: $0.displayBody, as: UTF8.self).contains("\"gzipped\": true") && $0.displayBody != $0.responseBody } == true,
      "inspector shows the gzip body decoded")
let br = recorded.first { $0.path == "/brotli" }
check(br.map { String(decoding: $0.displayBody, as: UTF8.self).contains("\"brotli\": true") } == true, "inspector shows the brotli body decoded")
let bigFlow = recorded.first { $0.host == "speed.cloudflare.com" }
check(bigFlow?.responseBytes == 70_000_000 && (bigFlow?.responseBody.count ?? 0) == ProxyServer.captureLimit,
      "big body: all bytes counted, only the first 32 MB kept in memory",
      "\(String(describing: bigFlow?.responseBytes)) \(String(describing: bigFlow?.responseBody.count))")
check(recorded.allSatisfy { $0.isComplete }, "every flow is marked complete at the end")
print("History")
check(recorded.count == 10, "10 flows recorded (one per request, not duplicated)", "got \(recorded.count)")
let secure = recorded.first { $0.scheme == "https" && $0.host == "example.com" }
check(secure?.status == 200 && secure?.url == "https://example.com/?q=1", "HTTPS flow has the right URL and status",
      "\(String(describing: secure?.url)) \(String(describing: secure?.status))")
let posted = recorded.first { $0.method == "POST" }
check(posted.map { String(decoding: $0.requestBody, as: UTF8.self) } == "user=alice", "POST body is recorded")
check(recorded.contains { $0.error != nil }, "failed request is recorded with its error")

print("Replay")
let edited = """
POST /post?via=replay HTTP/1.1
Host: httpbin.org
Content-Type: application/json
Content-Length: 1

{"user":"bob","role":"admin"}
"""
let parsed = try RawRequest.parse(target: "https://httpbin.org", text: edited)
check(parsed.headers.first { $0.name == "Content-Length" }?.value == "\(parsed.body.count)",
      "wrong Content-Length is fixed after editing the body")
let replayed = await Replayer.send(parsed, id: 1)
let echo = String(decoding: replayed.displayBody, as: UTF8.self)
check(replayed.status == 200 && echo.contains("\"role\": \"admin\"") && echo.contains("replay"),
      "edited request is sent and the server sees the new body and query", echo)
let noHost = try RawRequest.parse(target: "http://example.com", text: "GET / HTTP/1.1\n")
check(noHost.headers.first?.value == "example.com" && noHost.port == 80, "missing Host header is filled in from the target")
var badTarget = false
do { _ = try RawRequest.parse(target: "example.com", text: "GET / HTTP/1.1") } catch { badTarget = true }
check(badTarget, "target without http(s):// is rejected with a clear error")
let down = await Replayer.send(try RawRequest.parse(target: "https://no-such-host.invalid", text: "GET / HTTP/1.1"), id: 2)
check(down.error != nil && down.isComplete, "replay to a dead host returns an error instead of hanging")

print("Port handling")
let clash = ProxyServer(ca: ca) { _ in }
var clashFailed = false
do { try await clash.start(port: port) } catch { clashFailed = true }
check(clashFailed, "starting on a busy port fails (so the app can move to the next port)")
await clash.stop()

await proxy.stop()
print(failures == 0 ? "\nAll checks passed." : "\n\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
