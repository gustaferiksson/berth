import AppKit
import BerthCore
import SwiftUI

struct TerminalSettings: View {
    var body: some View {
        let configFile = GhosttyConfig.configFiles.last
        SettingsForm(page: .terminal) { id in
            switch id {
            case .ghosttyConfig:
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

            case .ghosttyTheme:
                LabeledContent(SettingsIndex.entry(id).title, value: GhosttyConfig.themeName ?? "Default")
                    .settingRow(id)

            case .terminalOverrides:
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

            default:
                EmptyView()
            }
        }
    }
}
