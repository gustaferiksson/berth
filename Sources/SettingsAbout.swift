import BerthCore
import SwiftUI

struct AboutSettings: View {
    @Environment(Store.self) private var store

    var body: some View {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        let updater = store.updater
        Form {
            Section {
                VStack(spacing: 8) {
                    Image(nsImage: NSImage(named: "AppIcon") ?? NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 76, height: 76)
                        .accessibilityHidden(true)
                    Text("Berth")
                        .font(.title2.bold())
                    Text("Version \(version) (\(build))")
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Text(SettingsIndex.page(.about).summary)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            Section {
                LabeledContent {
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
                        }
                    }
                } label: {
                    Text("Software Update")
                    updateStatus(updater.status)
                }
                .settingRow(.checkForUpdates)
            }
        }
        .formStyle(.grouped)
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
            Text(SettingsIndex.entry(.checkForUpdates).detail)
        }
    }
}
