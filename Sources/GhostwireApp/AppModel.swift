import AppKit
import Foundation
import Observation
import GhostwireCore

enum ProxyMode: String, CaseIterable, Identifiable {
    case separateChrome, wholeMac
    var id: Self { self }
    var title: String { self == .separateChrome ? "Chrome window" : "Whole Mac" }
    var subtitle: String {
        self == .separateChrome
            ? "A fresh Chrome window goes through Ghostwire. Your normal browsing is untouched."
            : "Safari, your normal Chrome and other apps all go through Ghostwire. Restored when you stop."
    }
    var icon: String { self == .separateChrome ? "macwindow.badge.plus" : "desktopcomputer" }
}

/// Quick filter bar above the table, like Safari Web Inspector's resource types.
enum ContentFilter: String, CaseIterable, Identifiable {
    case all = "All", fetch = "Fetch/XHR", doc = "Doc", js = "JS", css = "CSS", img = "Img", errors = "Errors"
    var id: Self { self }

    func matches(_ f: Flow) -> Bool {
        let t = f.mimeType
        switch self {
        case .all: return true
        case .fetch: return t.contains("json") || t.contains("xml") && !t.contains("html") || f.method != "GET" && !t.contains("html")
        case .doc: return t.contains("html")
        case .js: return t.contains("javascript") || t.contains("ecmascript")
        case .css: return t.contains("css")
        case .img: return t.hasPrefix("image/")
        case .errors: return f.error != nil || (f.status ?? 0) >= 400
        }
    }
}

enum SidebarItem: Hashable {
    case all
    case host(String)
    case replay(UUID)
}

/// One Replay tab: an editable request and every attempt sent from it.
struct ReplaySession: Identifiable {
    let id = UUID()
    var title: String
    var target: String          // https://host[:port]
    var text: String            // raw request the user edits
    var attempts: [Flow] = []
    var selectedAttempt: Int?   // index into attempts
    var isSending = false
    var error: String?
}

@MainActor @Observable
final class AppModel {
    var sidebar: SidebarItem? = .all
    var contentFilter: ContentFilter = .all
    var replays: [ReplaySession] = []
    var sortOrder = [KeyPathComparator(\Flow.id, order: .reverse)] // newest first
    var mode: ProxyMode = ProxyMode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .separateChrome {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "mode") }
    }
    var systemProxyOn = false
    /// First-launch setup sheet (`--welcome` forces it, for checking the screen).
    var showWelcome = !UserDefaults.standard.bool(forKey: "didWelcome") || CommandLine.arguments.contains("--welcome")
    var flows: [Flow] = []
    var selection: Set<Flow.ID> = []
    var search = ""
    var learnMode = true
    var port = UserDefaults.standard.object(forKey: "port") as? Int ?? 8080 {
        didSet { UserDefaults.standard.set(port, forKey: "port") }
    }
    var isRunning = false
    var activePort: Int?          // where the proxy actually listens (may differ from `port` if busy)
    var notice: String?           // non-blocking info shown in the status bar
    var isStarting = false
    var caTrusted = false
    /// Chrome profile folder (inside ~/Library/Application Support/Ghostwire) used for the proxied window.
    var chromeProfile = UserDefaults.standard.string(forKey: "chromeProfile") ?? "secops" {
        didSet { UserDefaults.standard.set(chromeProfile, forKey: "chromeProfile") }
    }
    var startStep = ""            // what one-click start is doing right now
    var alert: String?

    let ca: CertificateAuthority
    let dataDir: URL
    private var proxy: ProxyServer?

    init() {
        dataDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Ghostwire")
        do {
            ca = try CertificateAuthority(directory: dataDir)
        } catch {
            fatalError("Ghostwire could not create its certificate authority in \(dataDir.path): \(error)")
        }
    }

    /// Hosts seen so far with request counts, for the sidebar.
    var hosts: [(name: String, count: Int)] {
        Dictionary(grouping: flows, by: \.host).map { ($0.key, $0.value.count) }.sorted { $0.name < $1.name }
    }

    var visibleFlows: [Flow] {
        let q = search.trimmingCharacters(in: .whitespaces)
        var rows = flows
        if case .host(let h) = sidebar { rows = rows.filter { $0.host == h } }
        if contentFilter != .all { rows = rows.filter(contentFilter.matches) }
        rows = q.isEmpty ? rows : rows.filter {
            $0.url.localizedCaseInsensitiveContains(q) || $0.method.localizedCaseInsensitiveContains(q)
                || ($0.status.map { String($0).hasPrefix(q) } ?? false)
        }
        return rows.sorted(using: sortOrder)
    }

    var selectedFlow: Flow? {
        guard let id = selection.first else { return nil }
        return flows.last { $0.id == id }
    }

    // MARK: One-click start: proxy on → CA trusted → browser open

    func turnOn() async {
        isStarting = true
        defer { isStarting = false; startStep = "" }

        startStep = "Starting proxy…"
        guard await startProxy() else { return }

        startStep = "Checking certificate…"
        await refreshTrust()
        if !caTrusted {
            startStep = "Trusting Ghostwire CA — macOS will ask for your password…"
            await trustCA()
            if !caTrusted {
                alert = "The certificate wasn't trusted, so HTTPS sites will show warnings. You can trust it later from the shield button in the toolbar."
            }
        }

        if mode == .separateChrome {
            startStep = "Opening browser…"
            await openBrowser()
        } else {
            startStep = "Setting the Mac's proxy — macOS may ask for your password…"
            let port = activePort ?? port
            systemProxyOn = await Task.detached { SystemProxy.enable(port: port) }.value
            if !systemProxyOn { alert = "Couldn't change the Mac's proxy settings. Try the Separate Chrome window mode instead." }
        }
    }

    /// Starts the proxy. If the chosen port is busy, tries the next ones so it "just works".
    @discardableResult
    func startProxy() async -> Bool {
        if isRunning { return true }
        for candidate in port..<(port + 20) {
            let p = ProxyServer(ca: ca) { flow in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    // A flow arrives twice: when its headers come in, and again when it finishes.
                    if let i = flows.lastIndex(where: { $0.id == flow.id }) { flows[i] = flow } else { flows.append(flow) }
                    if selection.isEmpty { selection = [flow.id] } // never leave the detail pane blank
                }
            }
            do {
                try await p.start(port: candidate)
                proxy = p
                activePort = candidate
                isRunning = true
                if candidate != port { notice = "Port \(port) is in use by another program, so Ghostwire is using \(candidate)." }
                return true
            } catch {
                await p.stop()
            }
        }
        alert = "Ports \(port)–\(port + 19) are all in use. Pick another port in Settings (⌘,)."
        return false
    }

    func stopProxy() async {
        if systemProxyOn {
            _ = await Task.detached { SystemProxy.restore() }.value
            systemProxyOn = SystemProxy.isActive
        }
        // Update the UI first: closing long-lived connections (video, keep-alive) can take a while.
        let old = proxy
        proxy = nil
        isRunning = false
        activePort = nil
        if mode == .separateChrome { Self.closeBrowser() }
        await old?.stop()
    }

    /// How many requests (in the current host) each filter would show.
    func count(for filter: ContentFilter) -> Int {
        var rows = flows
        if case .host(let h) = sidebar { rows = rows.filter { $0.host == h } }
        return filter == .all ? rows.count : rows.filter(filter.matches).count
    }

    /// Keeps the detail pane useful: if the selection isn't visible any more, pick the newest visible request.
    func selectFirstIfNeeded() {
        let visible = visibleFlows
        if !visible.contains(where: { selection.contains($0.id) }) {
            selection = visible.first.map { [$0.id] } ?? []
        }
    }

    // MARK: Replay

    /// Opens a Replay session for a captured request and sends it right away (one click, no setup).
    func openReplay(_ flow: Flow, sendNow: Bool = true) {
        let defaultPort = (flow.scheme == "https" && flow.port == 443) || (flow.scheme == "http" && flow.port == 80)
        let target = "\(flow.scheme)://\(flow.host)\(defaultPort ? "" : ":\(flow.port)")"
        var text = flow.rawRequest + "\n"
        if !flow.requestBody.isEmpty { text += String(decoding: flow.requestBody, as: UTF8.self) }
        var session = ReplaySession(title: "\(flow.method) \(flow.host)\(flow.path.split(separator: "?").first.map(String.init) ?? "")",
                                    target: target, text: text)
        session.title = String(session.title.prefix(60))
        replays.append(session)
        sidebar = .replay(session.id)
        if sendNow { Task { await sendReplay(session.id) } }
    }

    /// A blank request for API testing.
    func newRequest() {
        let session = ReplaySession(title: "Request \(replays.count + 1)", target: "https://httpbin.org",
                                    text: "GET /json HTTP/1.1\nHost: httpbin.org\nAccept: application/json\n\n")
        replays.append(session)
        sidebar = .replay(session.id)
    }

    func sendReplay(_ id: UUID) async {
        guard let i = replays.firstIndex(where: { $0.id == id }), !replays[i].isSending else { return }
        let request: RawRequest
        do {
            request = try RawRequest.parse(target: replays[i].target, text: replays[i].text)
        } catch {
            replays[i].error = "\(error)"
            return
        }
        replays[i].error = nil
        replays[i].isSending = true
        let flow = await Replayer.send(request, id: replays[i].attempts.count + 1)
        guard let j = replays.firstIndex(where: { $0.id == id }) else { return } // closed while sending
        replays[j].attempts.append(flow)
        replays[j].selectedAttempt = replays[j].attempts.count - 1
        replays[j].isSending = false
    }

    func closeReplay(_ id: UUID) {
        replays.removeAll { $0.id == id }
        if sidebar == .replay(id) { sidebar = replays.last.map { .replay($0.id) } ?? .all }
    }

    func delete(_ ids: Set<Flow.ID>) {
        flows.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
    }

    func clear() {
        flows.removeAll()
        selection.removeAll()
    }

    // MARK: macOS integration

    func refreshTrust() async {
        caTrusted = await Shell.run("/usr/bin/security", ["verify-cert", "-c", ca.certURL.path, "-p", "basic"]).code == 0
    }

    func trustCA() async {
        let keychain = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Keychains/login.keychain-db").path
        _ = await Shell.run("/usr/bin/security", ["add-trusted-cert", "-r", "trustRoot", "-k", keychain, ca.certURL.path])
        await refreshTrust()
    }

    func untrustCA() async {
        _ = await Shell.run("/usr/bin/security", ["remove-trusted-cert", ca.certURL.path])
        await refreshTrust()
    }

    func showCAInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([ca.certURL])
    }

    func openBrowser() async {
        let port = activePort ?? port
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") != nil else {
            alert = "Google Chrome isn't installed. Set your browser's HTTP and HTTPS proxy to 127.0.0.1:\(port) instead."
            return
        }
        // Separate profile: your normal Chrome keeps working without the proxy.
        let name = chromeProfile.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-")
        let profile = dataDir.appendingPathComponent(name.isEmpty ? "secops" : name).path
        _ = await Shell.run("/usr/bin/open", ["-na", "Google Chrome", "--args",
                                              "--proxy-server=http://127.0.0.1:\(port)",
                                              "--proxy-bypass-list=<-loopback>", // also capture localhost apps
                                              "--user-data-dir=\(profile)", "--no-first-run",
                                              "--no-default-browser-check", "https://example.com"])
    }

    /// Quits only the Chrome Ghostwire opened (its own profile folder). Without the proxy that window can't load anything.
    nonisolated static func closeBrowser() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Ghostwire").path
        _ = Shell.runSync("/usr/bin/pkill", ["-TERM", "-f", "user-data-dir=\(dir)/"])
    }
}

enum Shell {
    static func run(_ path: String, _ args: [String]) async -> (code: Int32, output: String) {
        await Task.detached { runSync(path, args) }.value
    }

    static func runSync(_ path: String, _ args: [String]) -> (code: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
