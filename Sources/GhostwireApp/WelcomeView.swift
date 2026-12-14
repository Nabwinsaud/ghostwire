import AppKit
import SwiftUI

/// First-launch setup: asks for everything Ghostwire needs in one place, then starts capturing.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var trusting = false

    private var chromeInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") != nil
    }

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Welcome to Ghostwire").font(.title2.weight(.semibold))
                    Text("Two quick steps. Everything stays on this Mac.").foregroundStyle(.secondary)
                }
            }

            step(1, "Trust the Ghostwire certificate",
                 "Lets Ghostwire read HTTPS traffic. It was created on this Mac and never leaves it. macOS will ask for your password.") {
                if model.caTrusted {
                    Label("Trusted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else if trusting {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Trust…") {
                        trusting = true
                        Task { await model.trustCA(); trusting = false }
                    }
                }
            }

            step(2, "Choose what to capture", model.mode.subtitle) {
                Picker("", selection: $model.mode) {
                    ForEach(ProxyMode.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            if model.mode == .separateChrome && !chromeInstalled {
                Label("Google Chrome isn't installed. Install it, or choose Whole Mac.", systemImage: "exclamationmark.triangle.fill")
                    .font(Theme.small).foregroundStyle(.orange)
            }

            HStack {
                Button("Later") { finish() }
                Spacer()
                Button("Start Capturing") {
                    finish()
                    Task { await model.turnOn() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 520)
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: "didWelcome")
        dismiss()
    }

    private func step<Accessory: View>(_ n: Int, _ title: String, _ detail: String,
                                       @ViewBuilder accessory: () -> Accessory) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)")
                .font(Theme.smallBold).monospacedDigit()
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.secondary.opacity(0.2)))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.bodyMedium)
                Text(detail).font(Theme.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            accessory()
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
    }
}
