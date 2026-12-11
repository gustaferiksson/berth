import AppKit
import BerthCore
import SwiftUI

struct ConversationSettings: View {
    @AppStorage(GeneralSettings.conversationKey) private var isConversationEnabled = false
    @AppStorage(GeneralSettings.conversationViewKey) private var conversationView = "terminal"
    @AppStorage(ConversationTypography.bodyFontKey) private var bodyFont = ConversationTypeset.standard.bodyFont
    @AppStorage(ConversationTypography.bodyFamilyKey) private var bodyFamily = ConversationTypeset.standard.bodyFamily
    @AppStorage(ConversationTypography.bodySizeKey) private var bodySize = ConversationTypeset.standard.bodySize
    @AppStorage(ConversationTypography.lineSpacingKey) private var lineSpacing = ConversationTypeset.standard.lineSpacing
    @AppStorage(ConversationTypography.widthKey) private var width = ConversationTypeset.standard.width

    @AppStorage(ConversationShellCompleter.enabledKey) private var completesShell = false
    private let tine = TineStatus.shared
    private let familyGroups = ConversationTypography.familyGroups

    var body: some View {
        let tineStatus = Text(tine.isUnsupported ? "Needs tine 0.1.48" : tine.isAvailable ? "Tab accepts and Esc hides the list." : "Install and open tine to turn this on.")
        SettingsForm(page: .conversation, hidden: bodyFont == .custom ? [] : [.conversationBodyFamily], footers: [.conversationShellCompletions: tineStatus]) { id in
            row(id)
                .disabled(id != .conversationEnabled && !isConversationEnabled)
        }
    }

    @ViewBuilder
    private func row(_ id: SettingID) -> some View {
        switch id {
        case .conversationEnabled:
            Toggle(isOn: $isConversationEnabled) { SettingLabel(id) }
                .settingRow(id, key: GeneralSettings.conversationKey)

        case .conversationDefaultView:
            Picker(selection: $conversationView) {
                Text("Terminal").tag("terminal")
                Text("Conversation").tag("conversation")
            } label: {
                SettingLabel(id)
            }
            .settingRow(id, key: GeneralSettings.conversationViewKey)

        case .conversationShellCompletions:
            Toggle(isOn: $completesShell) { SettingLabel(id) }
                .disabled(!tine.isAvailable)
                .settingRow(id, key: ConversationShellCompleter.enabledKey)

        case .conversationStyle:
            Picker(selection: style) {
                ForEach(ConversationStyle.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                Text("Custom").tag(ConversationStyle?.none)
            } label: {
                SettingLabel(id)
            }
            .settingRow(id)

        case .conversationBodyFont:
            Picker(selection: $bodyFont) {
                Text("System").tag(ConversationBodyFont.system)
                Text("Monospaced").tag(ConversationBodyFont.monospaced)
                Text("Custom").tag(ConversationBodyFont.custom)
            } label: {
                SettingLabel(id)
            }
            .settingRow(id, key: ConversationTypography.bodyFontKey)

        case .conversationBodyFamily:
            Picker(selection: $bodyFamily) {
                Text("Choose a font").tag("")
                ForEach(familyGroups, id: \.title) { group in
                    Section(group.title) {
                        ForEach(group.families, id: \.self) { Text($0).tag($0) }
                    }
                }
            } label: {
                SettingLabel(id)
            }
            .settingRow(id, key: ConversationTypography.bodyFamilyKey)

        case .conversationBodySize:
            LabeledContent {
                Stepper("\(Int(size($bodySize).wrappedValue)) pt", value: size($bodySize), in: 11...20)
            } label: {
                SettingLabel(id)
            }
            .settingRow(id, key: ConversationTypography.bodySizeKey)

        case .conversationLineSpacing:
            Picker(selection: $lineSpacing) {
                Text("Compact").tag(ConversationLineSpacing.compact)
                Text("Normal").tag(ConversationLineSpacing.normal)
                Text("Comfortable").tag(ConversationLineSpacing.comfortable)
                Text("Relaxed").tag(ConversationLineSpacing.relaxed)
                Text("Spacious").tag(ConversationLineSpacing.spacious)
            } label: {
                SettingLabel(id)
            }
            .settingRow(id, key: ConversationTypography.lineSpacingKey)

        case .conversationMessageWidth:
            Picker(selection: $width) {
                Text("Narrow").tag(ConversationWidth.narrow)
                Text("Normal").tag(ConversationWidth.normal)
                Text("Full").tag(ConversationWidth.full)
            } label: {
                SettingLabel(id)
            }
            .settingRow(id, key: ConversationTypography.widthKey)

        case .resetConversationText:
            Button(SettingsIndex.entry(id).title) { apply(.standard) }
                .settingRow(id)

        default:
            EmptyView()
        }
    }

    private func size(_ stored: Binding<Double>) -> Binding<Double> {
        Binding(get: { stored.wrappedValue > 0 ? stored.wrappedValue : ConversationTypography.terminalSize.rounded() }, set: { stored.wrappedValue = $0 })
    }

    private var typeset: ConversationTypeset {
        ConversationTypeset(bodyFont: bodyFont, bodyFamily: bodyFamily, bodySize: bodySize, lineSpacing: lineSpacing, width: width)
    }

    private var style: Binding<ConversationStyle?> {
        Binding(
            get: {
                var current = typeset
                if current.bodyFont != .custom { current.bodyFamily = "" }

                return ConversationStyle.allCases.first { $0.typeset == current }
            },
            set: { style in
                guard let style else { return }

                apply(style.typeset)
            }
        )
    }

    private func apply(_ typeset: ConversationTypeset) {
        bodyFont = typeset.bodyFont
        bodyFamily = typeset.bodyFamily
        bodySize = typeset.bodySize
        lineSpacing = typeset.lineSpacing
        width = typeset.width
    }
}
