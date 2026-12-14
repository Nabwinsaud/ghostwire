import Foundation

/// "Whole Mac" mode: points macOS's own HTTP/HTTPS proxy setting at Ghostwire,
/// so Safari, your normal Chrome and other apps all go through it.
/// The previous settings are saved first and put back on stop, quit, or next launch after a crash.
enum SystemProxy {
    struct Setting: Codable { var enabled: Bool; var server: String; var port: String }
    struct Backup: Codable { var web: Setting; var secure: Setting }

    private static let key = "systemProxyBackup"
    private static let tool = "/usr/sbin/networksetup"

    static var isActive: Bool { UserDefaults.standard.data(forKey: key) != nil }

    static func enable(port: Int) -> Bool {
        var backup: [String: Backup] = [:]
        var cmds: [String] = []
        for s in services() {
            backup[s] = Backup(web: read("-getwebproxy", s), secure: read("-getsecurewebproxy", s))
            cmds += [cmd("-setwebproxy", s, "127.0.0.1", "\(port)"), cmd("-setsecurewebproxy", s, "127.0.0.1", "\(port)")]
        }
        guard !cmds.isEmpty else { return false }
        // Save before changing anything, so even a crash mid-way can be undone.
        UserDefaults.standard.set(try? JSONEncoder().encode(backup), forKey: key)
        if apply(cmds) { return true }
        UserDefaults.standard.removeObject(forKey: key)
        return false
    }

    /// Puts back whatever proxy settings the Mac had before. Safe to call when nothing is active.
    @discardableResult
    static func restore() -> Bool {
        guard let data = UserDefaults.standard.data(forKey: key),
              let backup = try? JSONDecoder().decode([String: Backup].self, from: data) else { return true }
        var cmds: [String] = []
        for (s, b) in backup {
            cmds += restoreCmd("-setwebproxy", "-setwebproxystate", s, b.web)
            cmds += restoreCmd("-setsecurewebproxy", "-setsecurewebproxystate", s, b.secure)
        }
        guard apply(cmds) else { return false }
        UserDefaults.standard.removeObject(forKey: key)
        return true
    }

    // MARK: helpers

    private static func services() -> [String] {
        // First line is a legend; "*" marks disabled services.
        Shell.runSync(tool, ["-listallnetworkservices"]).output
            .split(separator: "\n").dropFirst().map(String.init)
            .filter { !$0.isEmpty && !$0.hasPrefix("*") }
    }

    private static func read(_ flag: String, _ service: String) -> Setting {
        var d: [String: String] = [:]
        for line in Shell.runSync(tool, [flag, service]).output.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 { d[parts[0].trimmingCharacters(in: .whitespaces)] = parts[1].trimmingCharacters(in: .whitespaces) }
        }
        return Setting(enabled: d["Enabled"] == "Yes", server: d["Server"] ?? "", port: d["Port"] ?? "0")
    }

    private static func restoreCmd(_ set: String, _ state: String, _ s: String, _ p: Setting) -> [String] {
        p.enabled && !p.server.isEmpty ? [cmd(set, s, p.server, p.port)] : [cmd(state, s, "off")]
    }

    private static func cmd(_ args: String...) -> String {
        ([tool] + args).map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
    }

    private static func apply(_ cmds: [String]) -> Bool {
        let script = cmds.joined(separator: " && ")
        if Shell.runSync("/bin/sh", ["-c", script]).code == 0 { return true }
        // Not allowed without admin rights: ask once with the standard macOS password dialog.
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return Shell.runSync("/usr/bin/osascript", ["-e", "do shell script \"\(escaped)\" with administrator privileges"]).code == 0
    }
}
