import AppKit
import BerthCore
import SwiftUI

struct TerminalSettings: View {
    @State private var themeName: String?

    var body: some View {
        let configFile = GhosttyConfig.configFiles.last
        SettingsForm(page: .terminal) { id in
            if id == .ghosttyConfig {
                LabeledContent {
                    if let configFile {
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: configFile)])
                        }
                    }
                } label: {
                    Text(SettingsIndex.entry(id).title)
                    Text(configFile.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "None")
                }
                .settingRow(id)
            } else if id == .ghosttyTheme {
                LabeledContent(SettingsIndex.entry(id).title, value: themeName ?? "Default")
                    .settingRow(id)
                    .task { themeName = GhosttyConfig.themeName }
            } else if id == .terminalOverrides {
                LabeledContent {
                    Button("Edit…", action: GhosttyConfig.editOverrides)
                    Button("Reveal in Finder", action: GhosttyConfig.revealOverrides)
                } label: {
                    SettingLabel(id)
                }
                .settingRow(id)
                if let issue = GhosttyConfig.overrideIssue {
                    Text(issue)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            }
        }
    }
}
