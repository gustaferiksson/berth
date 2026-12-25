import SwiftUI

struct ChangesSheet: View {
    let sessionID: String

    @Environment(RemoteClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @AppStorage("changesWrapsLines") private var wraps = false
    @State private var showsCommitted: Bool?
    @State private var scope = Scope.allCases.first { String(describing: $0) == UserDefaults.standard.string(forKey: "snapshotChangesScope") }
    @State private var expanded: Set<RemoteClient.ChangeKey> = []

    private enum Scope: String, CaseIterable {
        case changes = "Changes"
        case pullRequests = "Pull Requests"
        case edited = "Edited"
    }

    var body: some View {
        NavigationStack {
            Group {
                switch client.changes[sessionID] {
                case let .loaded(changes):
                    content(changes)

                case .failed:
                    ContentUnavailableView {
                        Label("Couldn’t Load Changes", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text("Berth couldn’t read this session’s folder. It may not be a Git repository.")
                    } actions: {
                        Button("Try Again") { client.loadChanges(of: sessionID) }
                    }

                case nil:
                    ProgressView("Loading")
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .task(id: client.state) {
                guard client.state == .connected else { return }

                client.loadChanges(of: sessionID)
            }
        }
        .presentationDetents([.large])
        .presentationSizing(.page)
    }

    @ViewBuilder
    private func content(_ changes: RemoteChanges) -> some View {
        let isCommitted = showsCommitted ?? changes.uncommitted.isEmpty
        let changed = isCommitted ? changes.committed : changes.uncommitted
        let edited = changes.edited ?? []
        let pullRequests = changes.pullRequests ?? []
        let counts: [Scope: Int] = [.changes: Set((changes.uncommitted + changes.committed).map(\.path)).count, .pullRequests: pullRequests.count, .edited: edited.count]
        let hasScopes = changes.edited != nil || changes.pullRequests != nil
        let selected = hasScopes ? scope ?? [Scope.changes, .edited, .pullRequests].first { counts[$0, default: 0] > 0 } ?? .changes : .changes
        let files = selected == .edited ? edited : selected == .changes ? changed : []
        let source: RemoteClient.ChangeKey.Source = selected == .edited ? .edited : isCommitted ? .committed : .uncommitted
        let additions = files.reduce(0) { $0 + ($1.additions ?? 0) }
        let deletions = files.reduce(0) { $0 + ($1.deletions ?? 0) }
        let keys = selected == .pullRequests ? [] : files.map { RemoteClient.ChangeKey(sessionID: sessionID, path: $0.path, source: source) }

        ScrollView {
            LazyVStack(spacing: 12) {
                if hasScopes {
                    Picker("Scope", selection: Binding { selected } set: { scope = $0 }) {
                        ForEach(Scope.allCases, id: \.self) { Text("\($0.rawValue) \(counts[$0, default: 0].formatted())").tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                switch selected {
                case .changes:
                    if !changes.uncommitted.isEmpty, !changes.committed.isEmpty {
                        Picker("Changes", selection: Binding { isCommitted } set: { showsCommitted = $0 }) {
                            Text("Uncommitted").tag(false)
                            Text("Committed").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                    if files.isEmpty {
                        ContentUnavailableView {
                            Label("No Changes", systemImage: "checkmark.circle")
                        } description: {
                            Text("Nothing differs from the base on \(Text(changes.branch).monospaced()).")
                        }
                    }

                case .edited:
                    if files.isEmpty {
                        ContentUnavailableView {
                            Label("No Edited Files", systemImage: "pencil")
                        } description: {
                            Text("Files this session wrote that no change list shows.")
                        }
                    }

                case .pullRequests:
                    if pullRequests.isEmpty {
                        ContentUnavailableView {
                            Label("No Pull Requests", systemImage: "arrow.triangle.pull")
                        } description: {
                            Text("This session has no pull request yet.")
                        }
                    }
                    ForEach(pullRequests) { pullRequest in
                        NavigationLink(value: pullRequest) { SessionPullRequestRow(pullRequest: pullRequest) }
                            .buttonStyle(.plain)
                    }
                }
                ForEach(Array(zip(files, keys)), id: \.1) { file, key in
                    FileCard(file: file, key: key, wraps: wraps, isExpanded: Binding { expanded.contains(key) } set: { if $0 { expanded.insert(key) } else { expanded.remove(key) } })
                }
                if changes.isTruncated, selected == .changes {
                    Text("Showing the first \(RemoteChangesFeature.maxFiles) files of each list.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
        .navigationTitle(isCommitted ? changes.base.map { "Against \($0)" } ?? changes.branch : changes.branch)
        .navigationSubtitle(selected == .changes ? "+\(additions.formatted()) −\(deletions.formatted())" : "")
        .navigationDestination(for: RemoteSessionPullRequest.self) { PullRequestScreen(key: RemoteClient.PullRequestKey(sessionID: sessionID, number: $0.number)) }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                DiffOptionsMenu(wraps: $wraps, expanded: $expanded, keys: keys)
            }
        }
        .task(id: selected) {
            expanded.formUnion(keys.prefix(1))
        }
    }
}

struct DiffOptionsMenu: View {
    @Binding var wraps: Bool
    @Binding var expanded: Set<RemoteClient.ChangeKey>
    let keys: [RemoteClient.ChangeKey]

    var body: some View {
        Menu("Options", systemImage: "ellipsis") {
            Toggle("Wrap Lines", systemImage: "text.alignleft", isOn: $wraps)
            Section {
                Button("Expand All", systemImage: "chevron.down") { expanded.formUnion(keys.prefix(30)) }
                Button("Collapse All", systemImage: "chevron.right") { expanded.subtract(keys) }
            }
        }
    }
}

private struct SessionPullRequestRow: View {
    let pullRequest: RemoteSessionPullRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(pullRequest.title)
                .font(.headline)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
            HStack(spacing: 8) {
                PullRequestStatePill(state: pullRequest.state)
                Text("\(pullRequest.repository) #\(String(pullRequest.number))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let decision = pullRequest.reviewDecision, pullRequest.state == "Open" {
                    Text(decision.replacing("_", with: " ").capitalized)
                        .font(.caption)
                        .foregroundStyle(decision == "APPROVED" ? .green : decision == "CHANGES_REQUESTED" ? .red : .secondary)
                        .lineLimit(1)
                }
                if let checks = pullRequest.checks {
                    Image(systemName: ChecksStyle.symbol(checks))
                        .foregroundStyle(ChecksStyle.color(checks))
                        .accessibilityLabel(ChecksStyle.title(checks))
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
        .contentShape(.rect(cornerRadius: 12))
    }
}

struct FileCard: View {
    let file: RemoteChangedFile
    let key: RemoteClient.ChangeKey
    let wraps: Bool
    @Binding var isExpanded: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))

        VStack(spacing: 0) {
            Button { withAnimation(.smooth(duration: 0.2)) { isExpanded.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                    Image(systemName: ChangeStatus.symbol(file.status))
                        .foregroundStyle(ChangeStatus.color(file.status))
                        .accessibilityLabel(ChangeStatus.title(file.status))
                    layout {
                        Text(key.source == .edited ? file.path.replacing(/^\/Users\/[^\/]+\//, with: "~/") : file.path)
                            .font(.footnote.weight(.medium))
                            .monospaced()
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                            .truncationMode(.middle)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let additions = file.additions, let deletions = file.deletions {
                            Text("\(Text("+\(additions.formatted())").foregroundStyle(.green)) \(Text("−\(deletions.formatted())").foregroundStyle(.red))")
                                .font(.footnote)
                                .monospacedDigit()
                                .accessibilityLabel("\(additions) added, \(deletions) removed")
                        }
                    }
                }
                .padding(12)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(isExpanded ? "Collapses the diff" : "Shows the diff")
            if isExpanded {
                Divider()
                FileDiffBody(key: key, status: file.status, wraps: wraps)
            }
        }
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
        .clipShape(.rect(cornerRadius: 12))
    }
}

private struct FileDiffBody: View {
    let key: RemoteClient.ChangeKey
    let status: String
    let wraps: Bool

    @Environment(RemoteClient.self) private var client

    var body: some View {
        Group {
            switch client.diffs[key] {
            case let .loaded(diff) where diff.isBinary:
                Text("Berth can’t show a diff for binary files.")
                    .note()

            case let .loaded(diff) where diff.lines.isEmpty:
                Text(diff.isTruncated ? "This file is too large to show here." : status == "A" || key.source == .edited ? "Empty file" : "The file’s contents are the same.")
                    .note()

            case let .loaded(diff):
                DiffLines(diff: diff, language: key.path, wraps: wraps)

            case .failed:
                Button("Couldn’t Load Diff. Try Again") { client.loadDiff(key) }
                    .note()

            case nil:
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(16)
            }
        }
        .task(id: client.state) {
            guard client.state == .connected, client.diffs[key] == nil else { return }

            client.loadDiff(key)
        }
    }
}

private extension View {
    func note() -> some View {
        font(.footnote)
            .foregroundStyle(.secondary)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DiffLines: View {
    let diff: RemoteFileDiff
    let language: String
    let wraps: Bool

    private static let pageSize = 300

    // swiftlint:disable:next geometry_state - the sheet width, changes on rotation
    @State private var viewportWidth: CGFloat = 0
    @State private var highlighted: [AttributedString] = []
    @State private var shown = pageSize

    var body: some View {
        let lines = diff.lines.prefix(shown)
        let font = UIFont.monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
        let character = ("M" as NSString).size(withAttributes: [.font: font]).width
        let digits = lines.compactMap { max($0.old ?? 0, $0.new ?? 0) }.max().map { String($0).count } ?? 1
        let gutter = character * CGFloat(digits) + 8
        let longest = lines.map { $0.text.utf16.count + 4 * $0.text.utf8.count(where: { $0 == 9 }) }.max() ?? 0
        let width = max(viewportWidth, gutter * 2 + character * CGFloat(longest + 1) + 32)

        VStack(alignment: .leading, spacing: 0) {
            if wraps {
                rows(lines, gutter: gutter, width: nil)
            } else {
                ScrollView(.horizontal) {
                    rows(lines, gutter: gutter, width: width)
                }
                .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.width } action: { _, width in viewportWidth = width }
            }
            if diff.lines.count > shown {
                Button("Show \(min(Self.pageSize, diff.lines.count - shown).formatted()) More Lines") { shown += Self.pageSize }
                    .font(.footnote)
                    .padding(12)
                    .frame(maxWidth: .infinity)
            } else if diff.isTruncated {
                Text("Truncated")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(12)
            }
        }
        .font(.system(.footnote, design: .monospaced))
        .task(id: shown) {
            let rows = diff.lines.prefix(shown).map { (old: $0.kind == .removed || $0.kind == .context, new: $0.kind == .added || $0.kind == .context, text: $0.text.replacing("\t", with: "    ")) }
            highlighted = await CodeHighlighting.diffLines(rows, language: language)
        }
    }

    private func rows(_ lines: ArraySlice<RemoteDiffLine>, gutter: CGFloat, width: CGFloat?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                DiffRow(line: line, highlighted: highlighted.indices.contains(index) ? highlighted[index] : nil, gutter: gutter, width: width)
            }
        }
    }
}

enum ChangeStatus {
    static func symbol(_ status: String) -> String {
        status == "A" ? "plus.circle.fill" : status == "D" ? "minus.circle.fill" : status == "R" ? "arrow.right.circle.fill" : "pencil.circle.fill"
    }

    static func color(_ status: String) -> Color {
        status == "A" ? .green : status == "D" ? .red : status == "R" ? .blue : .orange
    }

    static func title(_ status: String) -> String {
        status == "A" ? "Added" : status == "D" ? "Deleted" : status == "R" ? "Renamed" : "Modified"
    }
}

private struct DiffRow: View {
    let line: RemoteDiffLine
    let highlighted: AttributedString?
    let gutter: CGFloat
    let width: CGFloat?

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if line.kind == .hunk {
                Text(line.text)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
            } else {
                Text(line.old.map(String.init) ?? "")
                    .frame(width: gutter, alignment: .trailing)
                    .foregroundStyle(.secondary)
                Text(line.new.map(String.init) ?? "")
                    .frame(width: gutter, alignment: .trailing)
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 8)
                Text("\(Text(verbatim: marker))\(Text(highlighted ?? AttributedString(line.text.replacing("\t", with: "    "))))")
            }
        }
        .lineLimit(width == nil ? nil : 1)
        .fixedSize(horizontal: width != nil, vertical: width == nil)
        .padding(.vertical, 1)
        .frame(width: width, alignment: .leading)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
        .background(tint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var marker: String {
        line.kind == .added ? "+" : line.kind == .removed ? "-" : " "
    }

    private var tint: Color {
        line.kind == .added ? .green.opacity(0.2) : line.kind == .removed ? .red.opacity(0.2) : line.kind == .hunk ? .accentColor.opacity(0.12) : .clear
    }

    private var label: String {
        switch line.kind {
        case .hunk: "Hunk \(line.text)"
        case .added: "Added, line \(line.new ?? 0): \(line.text)"
        case .removed: "Removed, line \(line.old ?? 0): \(line.text)"
        case .context: "Line \(line.new ?? 0): \(line.text)"
        }
    }
}
