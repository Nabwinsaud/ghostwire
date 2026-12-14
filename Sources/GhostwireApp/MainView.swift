import SwiftUI
import GhostwireCore

/// The whole window: sidebar (hosts) | history table on top, request/response below.
struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
        } detail: {
            Group {
                if case .replay(let id) = model.sidebar {
                    ReplayView(sessionID: id)
                } else if model.flows.isEmpty {
                    // Nothing to inspect yet: one calm, full-height empty state.
                    HistoryPane()
                } else {
                    VSplitView {
                        HistoryPane()
                            .frame(maxWidth: .infinity, minHeight: 160, idealHeight: 300, maxHeight: .infinity, alignment: .top)
                        DetailPane()
                            .frame(maxWidth: .infinity, minHeight: 320, idealHeight: 540, maxHeight: .infinity, alignment: .top)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .safeAreaInset(edge: .bottom, spacing: 0) { StatusBar() }
        }
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
        .searchable(text: $model.search, placement: .toolbar, prompt: "Filter URL, method, status")
        .toolbar { MainToolbar() }
        .onChange(of: model.sidebar) { model.selectFirstIfNeeded() }
        .onChange(of: model.contentFilter) { model.selectFirstIfNeeded() }
        .alert("Ghostwire", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("OK") { model.alert = nil }
        } message: { Text(model.alert ?? "") }
    }

    private var title: String {
        if case .host(let h) = model.sidebar { return h }
        if case .replay(let id) = model.sidebar { return model.replays.first { $0.id == id }?.title ?? "Replay" }
        return "All Traffic"
    }

    private var subtitle: String {
        if model.isStarting { return "Starting…" }
        guard let port = model.activePort else { return "Proxy off" }
        return "Capturing on 127.0.0.1:\(String(port))\(model.systemProxyOn ? " · Whole Mac" : "")"
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.sidebar) {
            Section("Proxy") {
                Label("All Traffic", systemImage: "arrow.left.arrow.right")
                    .badge(model.flows.count)
                    .tag(SidebarItem.all)
            }
            Section("Replay") {
                ForEach(model.replays) { r in
                    Label {
                        Text(r.title).lineLimit(1).truncationMode(.middle)
                    } icon: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .badge(r.attempts.count)
                    .tag(SidebarItem.replay(r.id))
                    .contextMenu {
                        Button("Close Replay", role: .destructive) { model.closeReplay(r.id) }
                    }
                }
                Button { model.newRequest() } label: {
                    Label("New Request", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Write an API request from scratch (⌘N)")
            }
            if !model.hosts.isEmpty {
                Section("Hosts") {
                    ForEach(model.hosts, id: \.name) { host in
                        Label(host.name, systemImage: "globe")
                            .lineLimit(1)
                            .badge(host.count)
                            .tag(SidebarItem.host(host.name))
                            .contextMenu {
                                Button("Copy Host") { copyToPasteboard(host.name) }
                                Button("Remove from History", role: .destructive) {
                                    model.delete(Set(model.flows.filter { $0.host == host.name }.map(\.id)))
                                    if model.sidebar == .host(host.name) { model.sidebar = .all }
                                }
                            }
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }
}

// MARK: - History

private struct HistoryPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            FilterBar()
            Divider()
            if model.flows.isEmpty {
                EmptyState().frame(maxHeight: .infinity)
            } else if model.visibleFlows.isEmpty {
                ContentUnavailableView.search(text: model.search)
            } else {
                table
            }
        }
    }

    private var table: some View {
        @Bindable var model = model
        return Table(model.visibleFlows, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("#", value: \.id) { f in
                Text("\(f.id)").font(Theme.small).monospacedDigit().foregroundStyle(.tertiary)
            }
            .width(min: 34, ideal: 44, max: 64)
            TableColumn("Method", value: \.method) { f in
                Text(f.method).font(Theme.smallBold).foregroundStyle(methodColor(f.method))
            }
            .width(min: 52, ideal: 62, max: 80)
            TableColumn("Host", value: \.host) { f in Text(f.host).lineLimit(1).truncationMode(.middle) }
                .width(min: 100, ideal: 190)
            TableColumn("Path", value: \.path) { f in Text(f.path).lineLimit(1).truncationMode(.middle) }
                .width(min: 140, ideal: 380)
            TableColumn("Status", value: \.statusSort) { f in
                Text(f.statusText).font(Theme.bodyMedium).monospacedDigit().foregroundStyle(statusColor(f.status))
            }
            .width(min: 48, ideal: 56, max: 70)
            TableColumn("Type", value: \.contentType) { f in Text(f.contentType).foregroundStyle(.secondary) }
                .width(min: 40, ideal: 80, max: 120)
            TableColumn("Size", value: \.responseSize) { f in
                Text(f.sizeText).monospacedDigit().foregroundStyle(.secondary)
            }
            .width(min: 56, ideal: 76, max: 100)
            TableColumn("Time", value: \.duration) { f in
                Text(f.durationText).monospacedDigit().foregroundStyle(.secondary)
            }
            .width(min: 56, ideal: 70, max: 100)
        }
        .font(Theme.table)
        .contextMenu(forSelectionType: Flow.ID.self) { ids in
            RowMenu(ids: ids)
        }
    }
}

private struct RowMenu: View {
    let ids: Set<Flow.ID>
    @Environment(AppModel.self) private var model

    var body: some View {
        let flows = model.flows.filter { ids.contains($0.id) }
        if let f = flows.first, flows.count == 1 {
            Button("Replay") { model.openReplay(f) }
            Button("Replay Without Sending") { model.openReplay(f, sendNow: false) }
            Divider()
            Button("Copy URL") { copyToPasteboard(f.url) }
            Button("Copy as cURL") { copyToPasteboard(f.curlCommand) }
            Button("Copy Response Body") { copyToPasteboard(String(decoding: f.displayBody, as: UTF8.self)) }
            Divider()
            Button("Show Only \(f.host)") { model.sidebar = .host(f.host) }
            Divider()
        }
        if !flows.isEmpty {
            Button(flows.count == 1 ? "Delete" : "Delete \(flows.count) Requests", role: .destructive) {
                model.delete(ids)
            }
        }
    }
}

/// Resource-type filter: a native segmented control with live counts, like Safari Web Inspector.
private struct FilterBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 10) {
            Picker("Type", selection: $model.contentFilter) {
                ForEach(ContentFilter.allCases) { f in
                    let n = model.count(for: f)
                    Text(f == .all || n == 0 ? f.rawValue : "\(f.rawValue)  \(n)").tag(f)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            if case .host(let host) = model.sidebar {
                // Make a host filter obvious and one click to undo, so new traffic is never "missing".
                Button { model.sidebar = .all } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal.decrease.circle.fill")
                        Text(host).lineLimit(1)
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .font(Theme.small)
                }
                .buttonStyle(.bordered).controlSize(.small)
                .help("Showing only \(host). Click to show all traffic.")
            }
            Spacer()
            Text("\(model.visibleFlows.count) of \(model.flows.count)")
                .font(Theme.small).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.horizontal, Theme.pad)
        .frame(height: Theme.barHeight + 6)
        .background(.bar)
    }
}

private struct EmptyState: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        ContentUnavailableView {
            Label(model.isRunning ? "Waiting for Traffic" : "Proxy Is Off",
                  systemImage: model.isRunning ? "antenna.radiowaves.left.and.right" : "bolt.horizontal.circle")
        } description: {
            if model.isStarting {
                Text(model.startStep)
            } else if model.isRunning {
                Text(model.systemProxyOn
                     ? "Browse in any app. Requests appear here as they happen."
                     : "Browse in the Ghostwire Chrome window. Requests appear here as they happen.")
            } else {
                Text("Start capturing to see every request your browser makes.\nEverything stays on this Mac.")
            }
        } actions: {
            if model.isStarting {
                ProgressView().controlSize(.small)
            } else if !model.isRunning {
                VStack(spacing: 10) {
                    Picker("Capture", selection: $model.mode) {
                        ForEach(ProxyMode.allCases) { Text($0.title).tag($0) }
                    }
                    .fixedSize()
                    Button("Start Capturing") { Task { await model.turnOn() } }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            } else if !model.systemProxyOn {
                Button("Open Chrome Window") { Task { await model.openBrowser() } }
            }
        }
    }
}

// MARK: - Detail

private struct DetailPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let flow = model.selectedFlow {
            FlowDetailView(flow: flow)
        } else {
            ContentUnavailableView("No Request Selected", systemImage: "cursorarrow.click",
                                   description: Text("Click a request in the list above to see what was sent and what came back."))
        }
    }
}

// MARK: - Status bar & toolbar

private struct StatusBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                let bytes = model.flows.reduce(0) { $0 + $1.responseBytes }
                Text("\(model.flows.count) requests")
                if bytes > 0 { Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) }
                if model.selection.count > 1 { Text("\(model.selection.count) selected") }
                if let notice = model.notice {
                    Label(notice, systemImage: "info.circle").foregroundStyle(.orange).lineLimit(1)
                    Button { model.notice = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                }
                Spacer()
                Label(model.caTrusted ? "CA trusted" : "CA not trusted",
                      systemImage: model.caTrusted ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(model.caTrusted ? Color.secondary : Color.orange)
            }
            .font(Theme.small).foregroundStyle(.secondary)
            .padding(.horizontal, Theme.pad)
            .frame(height: 24)
        }
        .background(.bar)
    }
}

private struct MainToolbar: ToolbarContent {
    @Environment(AppModel.self) private var model

    var body: some ToolbarContent {
        @Bindable var model = model
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Picker("Capture", selection: $model.mode) {
                    ForEach(ProxyMode.allCases) { mode in
                        Label(mode.title, systemImage: mode.icon).tag(mode)
                    }
                }
                .pickerStyle(.inline)
                .disabled(model.isRunning)
                Divider()
                Button("Open Chrome Window") { Task { await model.openBrowser() } }
                    .disabled(!model.isRunning)
            } label: {
                Label("Capture Mode", systemImage: model.mode.icon)
            }
            .help("Capture mode: \(model.mode.title)")

            Menu {
                Text(model.caTrusted ? "Ghostwire CA is trusted" : "Ghostwire CA is not trusted")
                Divider()
                Button("Trust CA…") { Task { await model.trustCA() } }.disabled(model.caTrusted)
                Button("Remove Trust") { Task { await model.untrustCA() } }.disabled(!model.caTrusted)
                Button("Show CA in Finder") { model.showCAInFinder() }
            } label: {
                Label("Certificate", systemImage: model.caTrusted ? "checkmark.shield" : "exclamationmark.shield")
            }
            .help(model.caTrusted ? "HTTPS certificate: trusted" : "HTTPS certificate: not trusted")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Toggle(isOn: $model.learnMode) { Label("Learn Mode", systemImage: "graduationcap") }
                .help("Learn mode: explain headers, methods and status codes (⌘L)")
            Button { model.clear() } label: { Label("Clear", systemImage: "trash") }
                .help("Clear history (⌘K)")
        }

        // The one primary action, prominent, at the trailing edge.
        ToolbarItem(placement: .primaryAction) {
            Button {
                Task { model.isRunning ? await model.stopProxy() : await model.turnOn() }
            } label: {
                Text(model.isStarting ? "Starting…" : model.isRunning ? "Stop" : "Start Capturing")
                    .frame(minWidth: 64)
            }
            .buttonStyle(.borderedProminent)
            .tint(model.isRunning ? .red : .accentColor)
            .disabled(model.isStarting)
            .help(model.isRunning ? "Stop capturing (⇧⌘P)" : "Start capturing (⇧⌘P)")
        }
    }
}
