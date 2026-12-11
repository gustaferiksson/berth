import BerthCore
import SwiftUI

struct AboutSettings: View {
    @Environment(Store.self) private var store

    var body: some View {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        let updater = store.updater
        VStack(spacing: 6) {
            Image(nsImage: NSImage(named: "AppIcon") ?? NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text("Berth")
                .font(.title.bold())
            Text("Version \(version) (\(build))")
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Text("A terminal for your Claude Code, Codex and Antigravity sessions.")
                .padding(.top, 6)
            HStack(spacing: 8) {
                if updater.isBusy {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(updater.status == .checking ? "Checking" : "Downloading")
                }
                if updater.staged != nil {
                    Button("Install and Relaunch", action: updater.installAndRelaunch)
                } else {
                    Button(SettingsIndex.entry(.checkForUpdates).title) { updater.check(.manual) }
                        .disabled(updater.isBusy)
                        .settingRow(.checkForUpdates)
                        .fixedSize()
                }
            }
            .padding(.top, 12)
            updateStatus(updater.status)
                .font(.callout)
                .frame(height: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .settingsReveal(page: .about)
    }

    @ViewBuilder
    private func updateStatus(_ status: AppUpdater.Status) -> some View {
        if status == .checking {
            Text("Checking for updates…").foregroundStyle(.secondary)
        } else if status == .downloading {
            Text("Downloading the update…").foregroundStyle(.secondary)
        } else if case let .upToDate(version) = status {
            Text("Berth \(version) is the latest version.").foregroundStyle(.secondary)
        } else if case let .ready(version) = status {
            Text(store.updater.isPostponed ? "Berth \(version) will be installed when you quit." : "Berth \(version) will be installed when sessions are idle.")
        } else if case let .blocked(message) = status {
            Text(message).foregroundStyle(.orange)
        } else if case let .failed(message) = status {
            Text(message).foregroundStyle(.red)
        } else {
            Text(" ")
        }
    }
}
