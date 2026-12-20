import BerthCore
import SwiftUI

struct BrowserExtensionRow: View {
    let entry: BrowserExtensionEntry
    let extensions: BrowserExtensions
    @Binding var removing: BrowserExtensionEntry?

    var body: some View {
        LabeledContent {
            HStack {
                Toggle("Enabled", isOn: Binding(get: { entry.isEnabled }, set: { extensions.setEnabled($0, for: entry.id) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                Menu {
                    Toggle("Pin to Toolbar", isOn: Binding(get: { entry.isPinned == true }, set: { extensions.setPinned($0, for: entry.id) }))
                        .disabled(!entry.isEnabled)
                    Divider()
                    Button("Remove…", role: .destructive) { removing = entry }
                } label: {
                    Label("Options for \(entry.name)", systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        } label: {
            Text(entry.name)
            if let error = extensions.errors[entry.id] {
                Text(error)
            }
        }
    }
}

extension BrowserExtensionSource {
    static func safariExtensions() async -> [Self] {
        let urls = await Task.detached {
            let applications = URL(filePath: "/Applications")
            let apps = assertingOffMain { (try? FileManager.default.contentsOfDirectory(at: applications, includingPropertiesForKeys: nil)) ?? [] }
            return apps.filter { $0.pathExtension == "app" }.flatMap { app in
                let plugIns = app.appending(path: "Contents/PlugIns")
                let bundles = assertingOffMain { (try? FileManager.default.contentsOfDirectory(at: plugIns, includingPropertiesForKeys: nil)) ?? [] }
                return bundles.filter { bundle in
                    let info = Bundle(url: bundle)?.infoDictionary?["NSExtension"] as? [String: Any]
                    return bundle.pathExtension == "appex" && info?["NSExtensionPointIdentifier"] as? String == "com.apple.Safari.web-extension"
                }
            }
        }.value
        return urls.map { Self(url: $0, kind: .safari) }
    }
}
