import SwiftUI
import GhostwireCore

/// Replay / API tester: edit the raw request on the left, ⌘↩ to send, every attempt kept on the right.
struct ReplayView: View {
    let sessionID: UUID
    @Environment(AppModel.self) private var model

    var body: some View {
        if let i = model.replays.firstIndex(where: { $0.id == sessionID }) {
            content(i)
        } else {
            ContentUnavailableView("Replay Closed", systemImage: "arrow.clockwise")
        }
    }

    private func content(_ i: Int) -> some View {
        @Bindable var model = model
        let session = model.replays[i]
        return VStack(spacing: 0) {
            // Target + Send
            HStack(spacing: 8) {
                Text("Target").font(Theme.smallBold).foregroundStyle(.secondary)
                TextField("https://example.com", text: $model.replays[i].target)
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.code)
                    .frame(minWidth: 160, maxWidth: 420)
                    .onSubmit { send() }
                if let error = session.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(Theme.small).foregroundStyle(.orange).lineLimit(1)
                        .help(error)
                }
                Spacer()
                if session.isSending { ProgressView().controlSize(.small) }
                Button { send() } label: {
                    Label("Send", systemImage: "paperplane.fill")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(session.isSending)
                .help("Send (⌘↩)")
            }
            .padding(.horizontal, Theme.pad)
            .frame(height: 44)
            Divider()

            // shortcut: equal halves (HStack) instead of HSplitView, which overflowed narrow windows; make draggable later.
            HStack(spacing: 0) {
                // Editable request
                VStack(spacing: 0) {
                    HStack {
                        Text("Request").font(Theme.smallBold)
                        Text("edit anything — method, path, headers, body").font(Theme.small).foregroundStyle(.tertiary)
                        Spacer()
                    }
                    .padding(.horizontal, Theme.pad).frame(height: Theme.barHeight)
                    Divider()
                    CodeEditor(text: $model.replays[i].text)
                }
                .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)
                Divider()

                // Attempts + response
                VStack(spacing: 0) {
                    attemptsBar(session, index: i)
                    Divider()
                    if let a = session.selectedAttempt, session.attempts.indices.contains(a) {
                        let flow = session.attempts[a]
                        responseSummary(flow)
                        Divider()
                        MessagePane(title: "Response", mime: flow.mimeType, head: flow.rawResponseHead,
                                    headers: flow.responseHeaders, payload: flow.displayBody, isResponse: true,
                                    cookies: flow.responseCookieRows)
                            .id("\(sessionID)-\(a)")
                    } else {
                        ContentUnavailableView {
                            Label(session.isSending ? "Sending…" : "Not Sent Yet", systemImage: "paperplane")
                        } description: {
                            Text("Press ⌘↩ to send. Each attempt is kept so you can compare responses.")
                        }
                    }
                }
                .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func send() {
        Task { await model.sendReplay(sessionID) }
    }

    private func attemptsBar(_ session: ReplaySession, index i: Int) -> some View {
        HStack(alignment: .bottom, spacing: 14) {
            Text("Attempts").font(Theme.smallBold).padding(.bottom, 7)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 14) {
                    ForEach(Array(session.attempts.enumerated()), id: \.offset) { n, flow in
                        Button { model.replays[i].selectedAttempt = n } label: {
                            VStack(spacing: 5) {
                                HStack(spacing: 4) {
                                    Text("#\(n + 1)").foregroundStyle(.secondary)
                                    Text(flow.statusText).foregroundStyle(statusColor(flow.status))
                                }
                                .font(session.selectedAttempt == n ? Theme.smallBold : Theme.small)
                                .monospacedDigit()
                                Rectangle().fill(session.selectedAttempt == n ? Color.accentColor : .clear).frame(height: 2)
                            }
                            .fixedSize().contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("\(flow.durationText) · \(flow.sizeText)")
                    }
                }
            }
            Spacer()
        }
        .padding(.horizontal, Theme.pad)
        .frame(height: Theme.barHeight, alignment: .bottom)
    }

    private func responseSummary(_ flow: Flow) -> some View {
        HStack(spacing: 6) {
            Text(flow.status.map { "\($0) \(flow.reason)" } ?? "Failed")
                .font(Theme.bodyMedium).foregroundStyle(statusColor(flow.status))
            Text("·").foregroundStyle(.tertiary)
            Text(flow.durationText).foregroundStyle(.secondary)
            if flow.responseBytes > 0 {
                Text("·").foregroundStyle(.tertiary)
                Text(flow.sizeText).foregroundStyle(.secondary)
            }
            if let e = flow.error { Text(e).foregroundStyle(.red).lineLimit(1) }
            Spacer()
            Button { copyToPasteboard(String(decoding: flow.displayBody, as: UTF8.self)) } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless).help("Copy response body")
        }
        .font(Theme.body).monospacedDigit()
        .padding(.horizontal, Theme.pad).frame(height: 30)
    }
}
