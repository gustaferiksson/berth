import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct BrowserExtensionSettings: View {
    @Environment(Store.self) private var store
    @AppStorage(BrowserExtensions.enabledKey) private var enabled = false
    @State private var safari: [BrowserExtensionSource] = []

    var body: some View {
        let extensions = store.browser.extensions
        Section {
            Toggle("Extensions", isOn: $enabled)
                .onChange(of: enabled) { extensions.setEnabled(enabled) }

            if enabled {
                ForEach(extensions.entries) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Toggle(entry.name, isOn: Binding(get: { entry.isEnabled }, set: { extensions.setEnabled($0, for: entry.id) }))
                            Toggle("Pin to Toolbar", isOn: Binding(get: { entry.isPinned == true }, set: { extensions.setPinned($0, for: entry.id) }))
                                .disabled(!entry.isEnabled)
                            Button("Remove", role: .destructive) { extensions.remove(entry.id) }
                        }
                        if let error = extensions.errors[entry.id] {
                            Text(error).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Button("Add Extension…") { addExtension() }
                ForEach(safari.filter { source in !extensions.entries.contains { $0.source == source } }, id: \.path) { source in
                    HStack {
                        Text(source.url.deletingPathExtension().lastPathComponent)
                        Spacer()
                        Button("Enable") { extensions.add(source) }
                    }
                }
            }
        } header: {
            Text("Extensions")
        } footer: {
            Text("Load an unpacked extension folder, a zip, a Chrome .crx file, or a Safari web extension from Applications. Each extension asks before it gets permissions.")
        }
        .task { safari = BrowserExtensionSource.safariExtensions() }
    }

    private func addExtension() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.zip, .folder] + [UTType(filenameExtension: "crx")].compactMap(\.self)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try store.browser.extensions.add(contentsOf: url)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

extension BrowserExtensionSource {
    static func safariExtensions() -> [Self] {
        let applications = URL(filePath: "/Applications")
        let apps = (try? FileManager.default.contentsOfDirectory(at: applications, includingPropertiesForKeys: nil)) ?? []
        return apps.filter { $0.pathExtension == "app" }.flatMap { app in
            let plugIns = app.appending(path: "Contents/PlugIns")
            let bundles = (try? FileManager.default.contentsOfDirectory(at: plugIns, includingPropertiesForKeys: nil)) ?? []
            return bundles.filter { bundle in
                let info = Bundle(url: bundle)?.infoDictionary?["NSExtension"] as? [String: Any]
                return bundle.pathExtension == "appex" && info?["NSExtensionPointIdentifier"] as? String == "com.apple.Safari.web-extension"
            }
            .map { Self(url: $0, kind: .safari) }
        }
    }
}
