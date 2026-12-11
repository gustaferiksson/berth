import BerthCore
import SwiftUI

struct ReviewSettings: View {
    @Environment(Store.self) private var store
    @AppStorage(GeneralSettings.reviewKey) private var isReviewEnabled = false
    @AppStorage(GeneralSettings.languageServersKey) private var areLanguageServersEnabled = false
    @AppStorage(LanguageServerEntry.storageKey) private var configuredServers = ""
    @State private var editedServer: LanguageServerEntry?
    @State private var copiesSize = 0
    @AppStorage(ReviewStyle.colorSchemeKey) private var reviewColorScheme = ReviewColorScheme.terminal
    @AppStorage(ReviewStyle.syntaxColorsKey) private var syntaxColors = SyntaxColorSource.terminal
    @AppStorage(ReviewStyle.fontFamilyKey) private var reviewFontFamily = ""
    @AppStorage(ReviewStyle.fontSizeKey) private var reviewFontSize = 0.0
    @AppStorage(ReviewStyle.lineHeightKey) private var reviewLineHeight = 1.3
    @AppStorage(ReviewStyle.showsMinimapKey) private var reviewShowsMinimap = true
    @AppStorage(ReviewStyle.showsBlameKey) private var reviewShowsBlame = true
    @AppStorage(ReviewStyle.wrapsLinesKey) private var reviewWrapsLines = false
    @AppStorage(ReviewDiffLayout.key) private var reviewDiffLayout = ReviewDiffLayout.auto
    @AppStorage(GeneralSettings.terminalBelowKey) private var reviewTerminalBelow = false
    @AppStorage(ReviewModel.changesAsTreeKey) private var reviewChangesAsTree = false

    var body: some View {
        let style = ReviewStyle(scheme: reviewColorScheme, fontFamily: reviewFontFamily, fontSize: reviewFontSize, lineHeightMultiple: reviewLineHeight, ghostty: store.theme).withSyntaxColors(syntaxColors)
        let unreadable = LanguageServerEntry.stored(configuredServers).unreadable.count
        let warning = Text("^[\(unreadable) entry](inflect: true) in languageServers couldn’t be read and won’t run.").foregroundStyle(.orange)
        SettingsForm(page: .review, hidden: servers.wrappedValue.isEmpty ? [.languageServerList] : [], footers: unreadable > 0 ? [.languageServerList: warning] : [:]) { id in
            row(id, style: style)
                .disabled(id != .reviewEnabled && !isReviewEnabled)
        }
        .task { copiesSize = await Task.detached { PullRequestCopy.totalSize(in: ReviewModel.pullRequestCopyCache) }.value }
        .sheet(item: $editedServer) { LanguageServerEditor(server: $0, servers: servers) }
    }

    @ViewBuilder
    private func row(_ id: SettingID, style: ReviewStyle) -> some View {
        switch id {
        case .reviewEnabled:
            Toggle(isOn: $isReviewEnabled) { SettingLabel(id) }
                .settingRow(id, key: GeneralSettings.reviewKey)

        case .reviewColorScheme:
            Picker(selection: $reviewColorScheme) {
                ForEach(ReviewColorScheme.allCases, id: \.self) { Text($0.title).tag($0) }
            } label: {
                SettingLabel(id)
            }
            .settingRow(id, key: ReviewStyle.colorSchemeKey)

        case .reviewSyntaxColors:
            Picker(selection: $syntaxColors) {
                ForEach(SyntaxColorSource.allCases, id: \.self) { Text($0.title).tag($0) }
            } label: {
                SettingLabel(id)
            }
            .settingRow(id, key: ReviewStyle.syntaxColorsKey)

        case .reviewFontFamily:
            Picker(selection: $reviewFontFamily) {
                Text("Terminal Font").tag("")
                Divider()
                ForEach(ReviewStyle.monospacedFamilies, id: \.self) { Text($0).tag($0) }
            } label: {
                SettingLabel(id)
            }
            .settingRow(id, key: ReviewStyle.fontFamilyKey)

        case .reviewFontSize:
            LabeledContent {
                Stepper("\(Int(style.font.pointSize)) pt", value: Binding(get: { Double(style.font.pointSize) }, set: { reviewFontSize = $0 }), in: 9...24)
            } label: {
                SettingLabel(id)
            }
            .settingRow(id, key: ReviewStyle.fontSizeKey)

        case .reviewLineHeight:
            LabeledContent {
                Stepper(reviewLineHeight.formatted(.number.precision(.fractionLength(1))), value: $reviewLineHeight, in: 1...2, step: 0.1)
            } label: {
                SettingLabel(id)
            }
            .settingRow(id, key: ReviewStyle.lineHeightKey)

        case .reviewShowsMinimap:
            Toggle(isOn: $reviewShowsMinimap) { SettingLabel(id) }
                .settingRow(id, key: ReviewStyle.showsMinimapKey)

        case .reviewShowsBlame:
            Toggle(isOn: $reviewShowsBlame) { SettingLabel(id) }
                .settingRow(id, key: ReviewStyle.showsBlameKey)

        case .reviewWrapsLines:
            Toggle(isOn: $reviewWrapsLines) { SettingLabel(id) }
                .settingRow(id, key: ReviewStyle.wrapsLinesKey)

        case .reviewStylePreview:
            ReviewStylePreview(style: style)
                .settingRow(id)

        case .reviewDiffLayout:
            Picker(selection: $reviewDiffLayout) {
                Text("Auto").tag(ReviewDiffLayout.auto)
                Text("Side by Side").tag(ReviewDiffLayout.sideBySide)
                Text("Inline").tag(ReviewDiffLayout.inline)
            } label: {
                SettingLabel(id)
            }
            .settingRow(id, key: ReviewDiffLayout.key)

        case .reviewTerminalBelow:
            Toggle(isOn: $reviewTerminalBelow) { SettingLabel(id) }
                .settingRow(id, key: GeneralSettings.terminalBelowKey)

        case .reviewChangesAsTree:
            Toggle(isOn: $reviewChangesAsTree) { SettingLabel(id) }
                .settingRow(id, key: ReviewModel.changesAsTreeKey)

        case .languageServersEnabled:
            Toggle(isOn: $areLanguageServersEnabled) { SettingLabel(id) }
                .settingRow(id, key: GeneralSettings.languageServersKey)

        case .deletePullRequestCopies:
            LabeledContent {
                Button("Delete PR Copies") {
                    for model in store.reviewModels.values { model.stopPullRequestCopies() }
                    PullRequestCopy.deleteAll(in: ReviewModel.pullRequestCopyCache)
                    copiesSize = 0
                }
                .disabled(copiesSize == 0)
            } label: {
                Text(SettingsIndex.entry(id).title)
                Text(Int64(copiesSize).formatted(.byteCount(style: .file)))
            }
            .settingRow(id)

        case .languageServerList:
            ForEach(servers) { $server in
                LabeledContent {
                    Button("Edit…") { editedServer = server }
                    Toggle("Enabled", isOn: $server.isEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                } label: {
                    Text(server.name)
                    Text(([server.command] + server.arguments).joined(separator: " "))
                }
                .settingRow(server.id == servers.wrappedValue.first?.id ? id : nil, key: LanguageServerEntry.storageKey)
            }
            .disabled(!areLanguageServersEnabled)

        case .addLanguageServer:
            Button(SettingsIndex.entry(id).title + "…") { editedServer = LanguageServerEntry(name: "", command: "") }
                .disabled(!areLanguageServersEnabled)
                .settingRow(id)

        default:
            EmptyView()
        }
    }

    private var servers: Binding<[LanguageServerEntry]> {
        Binding {
            LanguageServerEntry.configured(configuredServers)
        } set: { entries in
            configuredServers = LanguageServerEntry.storage(entries, keeping: LanguageServerEntry.stored(configuredServers).unreadable)
        }
    }
}

private struct ReviewStylePreview: View {
    let style: ReviewStyle

    private static let sample = #"""
    func greet(_ name: String) -> String {
        // Say hello
        let greeting = "Hi"
        let greeting = "Hello, \(name)!"
        return greeting.uppercased()
    }
    """#
    private static let lines = sample.split(separator: "\n").map { NSRange($0.startIndex..<$0.endIndex, in: sample) }
    private static let numbers = ["1", "2", "3", "3", "4", "5"]
    private static let spans = CodeHighlighter.spans(in: sample, language: "preview.swift")

    var body: some View {
        var code = AttributedString(Self.sample)
        code.font = Font(style.font)
        code.foregroundColor = Color(nsColor: style.foreground)
        for span in Self.spans {
            guard let range = Range(span.range, in: code) else { continue }

            code[range].foregroundColor = Color(nsColor: style.color(forCapture: span.capture))
            code[range].font = Font(style.font(forCapture: span.capture))
        }
        for (word, color) in [("\"Hi\"", style.removedWord), (#""Hello, \(name)!""#, style.addedWord)] {
            guard let range = code.range(of: word) else { continue }

            code[range].backgroundColor = Color(nsColor: color)
        }

        return VStack(spacing: 0) {
            ForEach(Self.lines.indices, id: \.self) { index in
                HStack(spacing: 12) {
                    Text(Self.numbers[index])
                        .font(Font(style.font))
                        .foregroundStyle(Color(nsColor: style.gutterForeground))
                        .frame(width: 20, alignment: .trailing)
                    Text(Range(Self.lines[index], in: code).map { AttributedString(code[$0]) } ?? "")
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: style.lineHeight)
                .background(Color(nsColor: index == 2 ? style.removedLine : index == 3 ? style.addedLine : .clear))
            }
        }
        .padding(.vertical, 8)
        .background(Color(nsColor: style.background), in: .rect(cornerRadius: 6))
    }
}
