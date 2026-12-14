// Ghostwire in the terminal: starts the proxy and prints every request live.
// Run: swift run ghostwire [port]
import Foundation
import GhostwireCore

setvbuf(stdout, nil, _IOLBF, 0) // print each line immediately, even when piped
let port = CommandLine.arguments.dropFirst().first.flatMap(Int.init) ?? 8080
let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Ghostwire")
let ca = try CertificateAuthority(directory: dir)

func color(_ status: Int?) -> String {
    switch status {
    case .some(200..<300): "\u{1B}[32m" // green
    case .some(300..<400): "\u{1B}[36m" // cyan
    case .some(400..<500): "\u{1B}[33m" // yellow
    default: "\u{1B}[31m"               // red: 5xx or failed
    }
}

let proxy = ProxyServer(ca: ca) { f in
    guard f.isComplete else { return }
    let status = f.status.map(String.init) ?? "ERR"
    let size = ByteCountFormatter.string(fromByteCount: Int64(f.responseBytes), countStyle: .file)
    var line = "\(color(f.status))\(status)\u{1B}[0m  \(f.method.padding(toLength: 6, withPad: " ", startingAt: 0)) \(f.url)"
    line += "  \u{1B}[2m\(Int(f.duration * 1000))ms \(size)\u{1B}[0m"
    if let e = f.error { line += "  \u{1B}[31m\(e)\u{1B}[0m" }
    print(line)
}

do {
    try await proxy.start(port: port)
} catch {
    print("Could not listen on port \(port): \(error)\nTry another port: swift run ghostwire 8081")
    exit(1)
}
print("""
\u{1B}[1m👻 Ghostwire listening on 127.0.0.1:\(port)\u{1B}[0m
CA certificate: \(ca.certURL.path)
Press Ctrl+C to stop.

""")
while true { try await Task.sleep(for: .seconds(3600)) }
