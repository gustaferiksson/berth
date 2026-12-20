import AppKit
import BerthCore
import SwiftUI
import UniformTypeIdentifiers

struct BrowserSettings: View {
    let page: SettingsTab
    @Environment(Store.self) private var store
    @AppStorage(BrowserModel.searchKey) private var search = BrowserSearch.duckDuckGo
    @AppStorage(BrowserModel.persistentDataKey) private var keepsWebsiteData = false
    @AppStorage(BrowserModel.appearanceKey) private var browserAppearance = BrowserAppearance.auto
    @AppStorage(BrowserModel.developerToolsKey) private var developerTools = true
    @AppStorage(BrowserAccess.Subject.browser.policyKey) private var agentControl = AgentBrowserPolicy.ask
    @AppStorage(BrowserExtensions.enabledKey) private var areExtensionsEnabled = false
    @State private var safari: [BrowserExtensionSource] = []
    @State private var removing: BrowserExtensionEntry?

    var body: some View {
        let extensions = store.browser.extensions
        SettingsForm(page: page, hidden: extensions.entries.isEmpty ? [.browserExtensionList] : [], values: [.extensions: areExtensionsEnabled ? "On" : "Off"]) { id in
            if id == .browserSearchEngine {
                Picker(selection: $search) {
                    ForEach(BrowserSearch.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    SettingLabel(id)
                }
                .settingRow(id, key: BrowserModel.searchKey)
            } else if id == .browserAppearance {
                Picker(selection: $browserAppearance) {
                    ForEach(BrowserAppearance.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    SettingLabel(id)
                }
                .settingRow(id, key: BrowserModel.appearanceKey)
            } else if id == .browserKeepsWebsiteData {
                Toggle(isOn: $keepsWebsiteData) { SettingLabel(id) }
                    .settingRow(id, key: BrowserModel.persistentDataKey)
            } else if id == .browserDeveloperTools {
                Toggle(isOn: $developerTools) { SettingLabel(id) }
                    .settingRow(id, key: BrowserModel.developerToolsKey)
            } else if id == .agentBrowserControl {
                Picker(selection: $agentControl) {
                    ForEach(AgentBrowserPolicy.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    SettingLabel(id)
                }
                .settingRow(id, key: BrowserAccess.Subject.browser.policyKey)
            } else if id == .browserExtensionsEnabled {
                Toggle(isOn: $areExtensionsEnabled) { SettingLabel(id) }
                    .onChange(of: areExtensionsEnabled) { extensions.setEnabled(areExtensionsEnabled) }
                    .settingRow(id, key: BrowserExtensions.enabledKey)
            } else if id == .browserExtensionList {
                ForEach(extensions.entries) { entry in
                    BrowserExtensionRow(entry: entry, extensions: extensions, removing: $removing)
                        .settingRow(entry.id == extensions.entries.first?.id ? id : nil, key: BrowserExtensions.entriesKey)
                }
                .disabled(!areExtensionsEnabled)
            } else if id == .addBrowserExtension {
                Button(SettingsIndex.entry(id).title + "…") { Task { await addExtension() } }
                    .disabled(!areExtensionsEnabled)
                    .settingRow(id)
                // swiftlint:disable:next foreach_inline_transform - a Form needs a fixed row count per element, and Safari lists a few extensions
                ForEach(safari.filter { source in !extensions.entries.contains { $0.source == source } }, id: \.path) { source in
                    HStack {
                        Text(source.url.deletingPathExtension().lastPathComponent)
                        Spacer()
                        Button("Enable") { extensions.add(source) }
                    }
                }
                .disabled(!areExtensionsEnabled)
            }
        }
        .task { safari = await BrowserExtensionSource.safariExtensions() }
        .confirmationDialog("Remove “\(removing?.name ?? "")”?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { entry in
            Button("Remove", role: .destructive) { extensions.remove(entry.id) }
        } message: { _ in
            Text("It stops running and its permissions are forgotten.")
        }
    }

    private func addExtension() async {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.zip, .folder] + [UTType(filenameExtension: "crx")].compactMap(\.self)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try await store.browser.extensions.add(contentsOf: url)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
