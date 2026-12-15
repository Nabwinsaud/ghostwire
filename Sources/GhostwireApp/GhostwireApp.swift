import SwiftUI

@main
struct GhostwireApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

    init() {
        // Used by scripts/build-app.sh: `GhostwireApp --render-icon out.png`
        if let i = CommandLine.arguments.firstIndex(of: "--render-icon"), i + 1 < CommandLine.arguments.count {
            renderIcon(to: CommandLine.arguments[i + 1])
            exit(0)
        }
        // Crash recovery: if a previous run left the Mac's proxy pointing at us, put it back.
        SystemProxy.restore()
    }

    var body: some Scene {
        Window("Ghostwire", id: "main") {
            MainView()
                .environment(model)
                .frame(minWidth: 980, minHeight: 640)
                .sheet(isPresented: Bindable(model).showWelcome) {
                    WelcomeView().environment(model)
                }
                .task {
                    await model.refreshTrust()
                    // `open Ghostwire.app --args --start-proxy`: start capturing without opening a browser.
                    if CommandLine.arguments.contains("--start-proxy") {
                        if !CommandLine.arguments.contains("--welcome") { model.showWelcome = false }
                        await model.startProxy()
                    }
                    // `--new-request`: open a blank Replay and send it (used to check the Replay screen).
                    if CommandLine.arguments.contains("--new-request") {
                        model.newRequest()
                        if case .replay(let id) = model.sidebar { await model.sendReplay(id) }
                    }
                }
        }
        .defaultSize(width: 1400, height: 880)
        .windowToolbarStyle(.unified)
        .commands { ProxyCommands(model: model) }

        Settings {
            SettingsView().environment(model)
        }
    }
}

/// Menu bar: Proxy menu with keyboard shortcuts, like any real Mac app.
struct ProxyCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandMenu("Proxy") {
            Button(model.isRunning ? "Stop Capturing" : "Start Capturing") {
                Task { model.isRunning ? await model.stopProxy() : await model.turnOn() }
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(model.isStarting)

            Button("Open Chrome Window") { Task { await model.openBrowser() } }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(!model.isRunning)

            Divider()
            Button("Replay Selected Request") {
                if let f = model.selectedFlow { model.openReplay(f) }
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(model.selectedFlow == nil)
            Button("New Request") { model.newRequest() }
                .keyboardShortcut("n", modifiers: .command)
            Divider()
            Button("Clear History") { model.clear() }
                .keyboardShortcut("k", modifiers: .command)
            Toggle("Learn Mode", isOn: Binding(get: { model.learnMode }, set: { model.learnMode = $0 }))
                .keyboardShortcut("l", modifiers: .command)
            Divider()
            Button("Trust Certificate…") { Task { await model.trustCA() } }
                .disabled(model.caTrusted)
            Button("Show Certificate in Finder") { model.showCAInFinder() }
            Button("Setup…") { model.showWelcome = true }
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                TextField("Proxy port", value: $model.port, format: .number.grouping(.never))
                    .disabled(model.isRunning)
                Picker("Capture mode", selection: $model.mode) {
                    ForEach(ProxyMode.allCases) { Text($0.title).tag($0) }
                }
                .disabled(model.isRunning)
                Text(model.mode.subtitle).font(.caption).foregroundStyle(.secondary)
                TextField("Chrome profile", text: $model.chromeProfile)
                Text("Folder in ~/Library/Application Support/Ghostwire. Keeps its own logins and extensions.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Proxy")
            } footer: {
                Text("Ghostwire only listens on 127.0.0.1 — nothing leaves this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Learning") {
                Toggle("Explain headers, methods and status codes", isOn: $model.learnMode)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when run as a bare binary (swift run) instead of a .app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        SystemProxy.restore() // never leave the Mac pointing at a proxy that's gone
        AppModel.closeBrowser()  // same for the Ghostwire Chrome window
    }
}
