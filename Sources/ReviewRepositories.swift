import BerthCore
import BerthUI
import Foundation
import SwiftUI

struct ReviewTaskHeader: View {
    let title: String
    let issue: IssueRef?
    let members: [SessionSummary]
    let currentID: String
    let pullRequestCount: Int
    let repositoryCount: Int
    let showsRepositories: Bool
    @Binding var isExpanded: Bool
    let activate: (String) -> Void
    var card: Binding<Bool>?
    var checks: PullRequestChecks.State?
    @State private var preview: ItemPreview?
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let card {
                Button { card.wrappedValue.toggle() } label: { heading(isCollapsed: !card.wrappedValue) }
                    .buttonStyle(.plain)
                    .accessibilityValue(card.wrappedValue ? "Expanded" : "Collapsed")
            } else {
                heading(isCollapsed: nil)
            }
            Button { isExpanded.toggle() } label: {
                HStack(spacing: 4) {
                    Text("^[\(members.count) session](inflect: true) · \(pullRequestCount) \(pullRequestCount == 1 ? "PR" : "PRs") · ^[\(repositoryCount) repo](inflect: true)")
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .accessibilityLabel(isExpanded ? "Hide Sessions" : "Show Sessions")
                }
                .font(.caption)
                .foregroundStyle(Color.secondary)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if isExpanded, card?.wrappedValue ?? true {
                ForEach(members.prefix(6)) { member in
                    let activity = store.liveBySession[member.id]?.activity
                    Button { activate(member.id) } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(activity == .working ? theme.working : activity.map { if case .needsInput = $0 { true } else { false } } == true ? theme.needsYou : Color.secondary.opacity(0.4))
                                .frame(width: 7, height: 7)
                            Text(member.title)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 4)
                            if showsRepositories {
                                Text(URL(filePath: member.checkout).lastPathComponent)
                                    .font(.caption)
                                    .foregroundStyle(Color.secondary)
                                    .lineLimit(1)
                                    .layoutPriority(-1)
                            }
                        }
                        .font(.callout)
                        .fontWeight(member.id == currentID ? .semibold : .regular)
                        .frame(height: 22)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help(member.title)
                }
                if members.count > 6 {
                    Text("\(members.count - 6) more")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }
            }
        }
        .padding(.horizontal, ReviewInset.content - ReviewInset.fill)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: issue) {
            preview = nil
            guard title.isEmpty, let url = issue?.url, let reference = ItemReference(url: url) else { return }

            let loaded = await ItemPreviewCache.shared.preview(for: reference)
            if !Task.isCancelled { preview = loaded }
        }
    }
}

private extension ReviewTaskHeader {
    func heading(isCollapsed: Bool?) -> some View {
        let shownTitle = title.isEmpty ? preview?.title ?? "" : title
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                if let issue { IssueStatePill(issue: issue) }
                Spacer(minLength: 0)
                if let isCollapsed {
                    if isCollapsed, let checks { ReviewChecksIndicator(state: checks) }
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.secondary)
                        .accessibilityHidden(true)
                }
            }
            Text(shownTitle)
                .font(.headline)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .help(shownTitle)
            if let issue {
                Text(verbatim: issue.repository)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }
}

struct ReviewChecksIndicator: View {
    let state: PullRequestChecks.State
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        Group {
            if state == .running {
                Circle().frame(width: 7, height: 7)
            } else {
                Image(systemName: state == .passed ? "checkmark" : "xmark")
                    .imageScale(.small)
                    .fontWeight(.bold)
            }
        }
        .foregroundStyle(state == .passed ? theme.working : state == .failed ? theme.closed : theme.needsYou)
        .accessibilityLabel("Checks \(state.rawValue)")
        .help("Checks \(state.rawValue) on every pull request in this card")
    }
}

struct ReviewIssueCardChrome: ViewModifier {
    @Environment(\.ghosttyTheme) private var theme

    func body(content: Content) -> some View {
        content
            .background(theme.foreground.opacity(0.05), in: .rect(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(theme.foreground.opacity(0.1)))
    }
}

struct ReviewRepoRow: Identifiable {
    let id: String
    let name: String
    let branch: String?
    let base: String?
    let pullRequests: [PullRequest]
}

struct ReviewRepoSelection: Equatable {
    private static let separator = "\u{1F}"

    let root: String
    let issue: String?
    let pullRequest: Int?

    init(_ raw: String) {
        let parts = raw.components(separatedBy: Self.separator)
        root = parts[0]
        issue = parts.count > 1 ? parts[1] : nil
        pullRequest = parts.count > 2 ? Int(parts[2]) : nil
    }

    static func id(root: String, issue: String?, pullRequest: Int?) -> String {
        [root, issue, pullRequest.map(String.init)].compactMap(\.self).joined(separator: separator)
    }
}

struct ReviewRepoRows<RowMenu: View>: View {
    let rows: [ReviewRepoRow]
    let isSelected: (String) -> Bool
    let select: (String) -> Void
    @ViewBuilder let menu: (String) -> RowMenu
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        VStack(spacing: 2) {
            ForEach(rows) { row in
                HStack(spacing: 8) {
                    Button { select(row.id) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: row.id == "all" ? "square.stack.3d.up" : "folder")
                                .foregroundStyle(theme.secondary)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(row.name)
                                    .fontWeight(.semibold)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                if row.id != "all" {
                                    ReviewBranchCaption(branch: row.branch, base: row.base)
                                }
                            }
                            .frame(minWidth: 88, alignment: .leading)
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    if !row.pullRequests.isEmpty {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                ForEach(row.pullRequests, id: \.number) { pullRequest in
                                    PullRequestTag(pullRequest: pullRequest)
                                }
                            }
                            .fixedSize()
                            Text("\(row.pullRequests.count) PR\(row.pullRequests.count == 1 ? "" : "s")")
                                .font(.caption)
                                .foregroundStyle(theme.secondary)
                                .lineLimit(1)
                        }
                        .layoutPriority(1)
                    }
                }
                .font(.callout)
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .frame(minHeight: 28)
                .background(theme.foreground.opacity(isSelected(row.id) ? 0.09 : 0), in: .rect(cornerRadius: 8))
                .help(row.id == "all" ? "Show every repository" : "Show \(row.name)")
                .contextMenu { menu(row.id) }
            }
        }
        .padding(.horizontal, 4)
        #if DEBUG
        .onChange(of: rows.map { "\($0.id) \(isSelected($0.id))" }, initial: true) { Snapshot.recordRepoRows(rows, isSelected: isSelected) }
        #endif
    }
}

struct ReviewAddFolderMenu<AddFolder: View>: View {
    @ViewBuilder let addFolder: () -> AddFolder
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        Menu {
            addFolder()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text("Add Folder")
            }
            .font(.caption)
            .foregroundStyle(theme.secondary)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
        .padding(.bottom, 4)
    }
}

struct ReviewPullRequestFailure: LocalizedError {
    let message: String

    var errorDescription: String? { message }
}

nonisolated struct ReviewPullRequestLocation: Hashable, Sendable {
    let link: PullRequestLink
    let root: String
}

struct ReviewPullRequest: Identifiable {
    let location: ReviewPullRequestLocation
    let pullRequest: PullRequest

    var id: PullRequestLink { location.link }
}

extension ReviewPullRequest {
    init(pullRequest: PullRequest, repository: String, root: String) {
        self.init(location: ReviewPullRequestLocation(link: PullRequestLink(repository: repository.lowercased(), number: pullRequest.number), root: root), pullRequest: pullRequest)
    }
}

nonisolated struct ReviewPullRequestFiles: Sendable {
    let compare: ReviewCompare
    let files: [ReviewFile]
    let tree: [ReviewFileTree]

    init(compare: ReviewCompare, files: [ReviewFile]) {
        self.compare = compare
        self.files = files
        tree = ReviewFileTree.compactNodes(files.map(\.path))
    }
}

extension ReviewModel {
    func openPullRequestFile(_ file: ReviewFile, of entry: ReviewPullRequest, compare: ReviewCompare) async {
        guard file.status != .deleted, case let .range(_, head) = compare else { return }

        let root = entry.location.root
        if let branch = entry.pullRequest.headRefName,
           let worktree = await PullRequestCheckout.checkedOutWorktree(branch: branch, head: head, in: root),
           await Store.shared.openWorktreeFile(file.path, in: worktree, origin: ReviewPullRequestOrigin(link: entry.id, behind: worktree.behind, ahead: worktree.ahead), from: self) {
            return
        }
        let copy = await pullRequestCopy(of: entry, head: head)
        if copy == nil, changes?.root == root, FileManager.default.fileExists(atPath: (root as NSString).appendingPathComponent(file.path)) {
            open(workingDocument(file.path))
            return
        }

        let document = ReviewDocument(path: file.path, compare: .range(base: head, head: head), root: root, pullRequestLink: entry.id)
        rangeFiles[document] = ReviewFile(path: file.path, oldPath: nil, status: .modified, additions: nil, deletions: nil)
        open(document)
    }
}

struct ReviewOtherPullRequests: View {
    let entries: [ReviewPullRequest]
    let model: ReviewModel
    let changesAsTree: Bool
    let groupExpansion: (String) -> Binding<Bool>
    @State private var unlimited: Set<RecentBucket> = []
    @Environment(\.ghosttyTheme) private var theme

    private static let visibleLimit = 5

    var body: some View {
        let active = entries.filter { [.open, .draft].contains($0.pullRequest.state) }
        let finished = entries.filter { ![.open, .draft].contains($0.pullRequest.state) }
        if finished.count <= Self.visibleLimit {
            rows(active + finished)
        } else {
            rows(active)
            ForEach(Self.groups(of: finished), id: \.bucket) { group in
                finishedGroup(group.bucket, group.entries)
            }
        }
    }

    private static func groups(of finished: [ReviewPullRequest]) -> [(bucket: RecentBucket, entries: [ReviewPullRequest])] {
        let now = Date.now
        let newestFirst = finished.sorted { ($0.pullRequest.closedAt ?? .distantPast, $0.id.number) > ($1.pullRequest.closedAt ?? .distantPast, $1.id.number) }
        return RecentBucket.allCases.compactMap { bucket in
            let members = newestFirst.filter { RecentBucket(date: $0.pullRequest.closedAt ?? .distantPast, now: now, calendar: .current) == bucket }
            return members.isEmpty ? nil : (bucket, members)
        }
    }

    @ViewBuilder
    private func finishedGroup(_ bucket: RecentBucket, _ members: [ReviewPullRequest]) -> some View {
        let isExpanded = groupExpansion(bucket.rawValue)
        let inUse = members.filter { model.selectedDocument?.pullRequestLink == $0.id || model.expandedPullRequests.contains($0.id) }
        let showsAll = unlimited.contains(bucket)
        let capped = members.enumerated().filter { index, entry in showsAll || index < Self.visibleLimit || inUse.contains { $0.id == entry.id } }.map(\.element)
        SidebarSectionHeader<EmptyView, EmptyView>(title: bucket.title, help: "Merged or closed pull requests, grouped by the day they finished", count: members.count, isExpanded: isExpanded, accessory: nil, replacementTitle: nil)
            .reviewRow()
        if isExpanded.wrappedValue {
            rows(capped)
            if showsAll || capped.count < members.count {
                ShowMoreRow(isExpanded: showsAll, hiddenCount: members.count - capped.count) {
                    if showsAll { unlimited.remove(bucket) } else { unlimited.insert(bucket) }
                }
            }
        } else {
            rows(inUse)
        }
    }

    private func rows(_ shown: [ReviewPullRequest]) -> some View {
        ForEach(shown) { entry in
            let link = entry.id
            let isExpanded = model.expandedPullRequests.contains(link)
            ReviewCompactPullRequestRow(entry: entry, model: model, isExpanded: isExpanded) {
                if isExpanded {
                    model.expandedPullRequests.remove(link)
                } else {
                    Task { await model.expandPullRequest(entry) }
                }
            }
            .reviewRow()
            if isExpanded {
                if model.loadingPullRequests[entry.location] != nil {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Loading Changed Files")
                        .frame(height: 24)
                        .reviewRow(leading: ReviewInset.tree)
                } else if let loaded = model.pullRequestFiles[entry.location], !loaded.files.isEmpty {
                    if changesAsTree {
                        let files = Dictionary(loaded.files.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
                        ForEach(loaded.tree) { node in
                            ReviewPullRequestFileNode(node: node, files: files, entry: entry, compare: loaded.compare, model: model)
                        }
                    } else {
                        ForEach(loaded.files, id: \.path) { file in
                            ReviewPullRequestFileRow(file: file, entry: entry, compare: loaded.compare, model: model)
                        }
                    }
                } else {
                    Text("No changed files")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .reviewRow(top: 4, bottom: 4, leading: ReviewInset.tree)
                }
            }
        }
    }
}

private struct ReviewPullRequestFileNode: View {
    let node: ReviewFileTree
    let files: [String: ReviewFile]
    let entry: ReviewPullRequest
    let compare: ReviewCompare
    let model: ReviewModel
    var depth = 1
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        if let children = node.children {
            let folder = ReviewDocument(path: node.path, compare: compare, root: entry.location.root, pullRequestLink: entry.id)
            let isExpanded = !model.collapsedChangeFolders.contains(folder)
            ReviewFolderRow(isExpanded: isExpanded, depth: depth, verticalPadding: 0, minHeight: 28) {
                if isExpanded { model.collapsedChangeFolders.insert(folder) } else { model.collapsedChangeFolders.remove(folder) }
            } label: {
                Label {
                    Text(node.name)
                        .monospaced()
                        .foregroundStyle(theme.foreground)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .fontWeight(.regular)
                } icon: {
                    Image(systemName: "folder")
                        .foregroundStyle(theme.secondary)
                }
                .font(.subheadline)
                .help(node.path)
            }
            if isExpanded {
                ForEach(children) { Self(node: $0, files: files, entry: entry, compare: compare, model: model, depth: depth + 1) }
            }
        } else if let file = files[node.path] {
            ReviewPullRequestFileRow(file: file, entry: entry, compare: compare, model: model, depth: depth + 1)
        }
    }
}

private struct ReviewPullRequestFileRow: View {
    let file: ReviewFile
    let entry: ReviewPullRequest
    let compare: ReviewCompare
    let model: ReviewModel
    var depth = 1

    var body: some View {
        let root = entry.location.root
        let document = ReviewDocument(path: file.path, compare: compare, root: root, pullRequestLink: entry.id)
        let open: () -> Void = { Task { await model.openPullRequestFile(file, of: entry, compare: compare) } }
        let local = model.changes?.root == root ? (root as NSString).appendingPathComponent(file.path) : nil
        ReviewHistoricalFileButton(file: file, document: document, model: model, openFile: file.status == .deleted ? nil : open, minHeight: 28, trailingPadding: 0)
            .reviewRow(leading: Double(depth) * ReviewInset.tree)
            .id(document)
            .contextMenu {
                if file.status != .deleted {
                    Button("Open File", systemImage: "doc", action: open)
                }
                if let local, FileManager.default.fileExists(atPath: local) {
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: local)]) }
                }
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(local ?? file.path, forType: .string)
                }
            }
    }
}

struct ReviewFolderRow<Label: View>: View {
    let isExpanded: Bool
    let depth: Int
    var verticalPadding = 6.5
    var minHeight: CGFloat?
    let toggle: () -> Void
    @ViewBuilder let label: () -> Label
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.secondary)
                    .frame(width: 10)
                    .accessibilityHidden(true)
                label()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, verticalPadding)
            .frame(minHeight: minHeight)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .reviewRow(leading: Double(depth) * ReviewInset.tree)
    }
}

struct ReviewBranchCaption: View {
    let branch: String?
    let base: String?
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let branchOnly = Text(branch ?? " ")
        ViewThatFits(in: .horizontal) {
            if let branch, let base {
                Text("\(branch) → \(base.trimmingPrefix("origin/"))")
                    .fixedSize()
            }
            branchOnly
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.caption.monospaced())
        .foregroundStyle(theme.branch)
        .help(branch.map { "\($0)\(base.map { " → \($0)" } ?? "")" } ?? "")
        .transaction { $0.animation = nil }
    }
}

struct ReviewRepositoryHeader<Accessory: View>: View {
    let title: String
    let help: String
    let branch: String?
    let base: String?
    let isExpanded: Binding<Bool>
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        SidebarSectionHeader(title: title, help: help, count: nil, isExpanded: isExpanded, accessory: nil as EmptyView?, replacementTitle: titleButton)
    }

    private var titleButton: some View {
        Button { isExpanded.wrappedValue.toggle() } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(title)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(minWidth: 88, alignment: .leading)
                    Spacer(minLength: 0)
                    accessory()
                        .layoutPriority(1)
                }
                ReviewBranchCaption(branch: branch, base: base)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityValue(isExpanded.wrappedValue ? "expanded" : "collapsed")
    }
}

struct ReviewRepositoryAccessory: View {
    let pullRequests: [PullRequest]
    let hiding: Int?
    let fileCount: Int?
    var isStale = false
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let shown = pullRequests.filter { $0.number != hiding }
        let merged = shown.filter { $0.state == .merged }
        let files = fileCount.map { $0 == 1 ? "1 file" : "\($0) files" }
        let total = "\(shown.count) PR\(shown.count == 1 ? "" : "s")"
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                if let files {
                    Text(files).foregroundStyle(theme.secondary)
                }
                ForEach(shown, id: \.number) { pullRequest in
                    if pullRequest.state != .merged { PullRequestTag(pullRequest: pullRequest) }
                }
                if !merged.isEmpty {
                    Text("\(merged.count) merged").foregroundStyle(theme.merged)
                }
            }
            .fixedSize()
            HStack(spacing: 6) {
                if let files {
                    Text(files).foregroundStyle(theme.secondary)
                }
                if !shown.isEmpty {
                    Text(total)
                }
            }
            .fixedSize()
            Text(files ?? (shown.isEmpty ? "" : total))
                .foregroundStyle(theme.secondary)
                .lineLimit(1)
        }
        .font(.caption)
        .opacity(isStale ? 0.6 : 1)
        .help(isStale ? "Last known status" : merged.isEmpty ? "" : "Merged pull requests \(merged.map { "#\($0.number)" }.joined(separator: ", "))")
        .animation(.easeInOut(duration: 0.2), value: hiding)
    }
}

struct ReviewSubheading: View {
    let title: String
    let count: Int
    var files: [ReviewFile]?

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let files {
                ReviewFileStats(files: files)
                    .font(.subheadline)
            }
            Text(count, format: .number)
                .font(.caption.monospacedDigit())
                .fixedSize()
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(Color.secondary)
        .frame(height: 22)
        .reviewRow(top: 8)
    }
}

enum ReviewInset {
    static let fill = 8.0
    static let content = 16.0
    static let tree = 18.0
}

struct ReviewFileStats: View {
    let additions: Int?
    let deletions: Int?
    @Environment(\.ghosttyTheme) private var theme

    init(file: ReviewFile) {
        additions = file.additions
        deletions = file.deletions
    }

    init(files: [ReviewFile]) {
        additions = files.compactMap(\.additions).reduce(0, +)
        deletions = files.compactMap(\.deletions).reduce(0, +)
    }

    var body: some View {
        let additions = additions.flatMap { $0 > 0 ? $0 : nil }
        let deletions = deletions.flatMap { $0 > 0 ? $0 : nil }
        var text = AttributedString()
        if let additions {
            var part = AttributedString("+\(additions)")
            part.foregroundColor = theme.working
            text += part
        }
        if additions != nil, deletions != nil { text += AttributedString(" ") }
        if let deletions {
            var part = AttributedString("−\(deletions)")
            part.foregroundColor = theme.closed
            text += part
        }
        return Text(text)
            .monospacedDigit()
            .fixedSize()
            .accessibilityLabel([additions.map { "\($0) additions" }, deletions.map { "\($0) deletions" }].compactMap(\.self).joined(separator: ", "))
    }
}

extension View {
    func reviewRow(top: Double = 0, bottom: Double = 0, leading: Double = 0) -> some View {
        padding(.leading, leading)
            .padding(.top, top)
            .padding(.bottom, bottom)
            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
            .listRowSeparator(.hidden)
    }
}

struct ReviewBranchCommitRow: View {
    let commit: ReviewCommit
    let model: ReviewModel
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        Button { store.reveal(.commit(commit.sha, model: model)) } label: { row }
            .buttonStyle(.plain)
            .contextMenu {
                RevealMenu(target: .commit(commit.sha, model: model)) {
                    Button("Copy SHA") { copyToPasteboard(commit.sha) }
                }
            }
    }

    private var row: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(commit.isPushed ? theme.secondary : .clear)
                .strokeBorder(commit.isPushed ? .clear : theme.needsYou, lineWidth: 1.25)
                .frame(width: 7, height: 7)
                .help(commit.isPushed ? "Pushed" : "Not pushed")
            Text(commit.sha)
                .font(.caption.monospaced())
                .foregroundStyle(theme.secondary)
            Text(commit.subject)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Text(age(since: commit.date))
                .font(.caption)
                .foregroundStyle(theme.secondary)
        }
        .frame(height: 22)
        .contentShape(.rect)
        .help(commit.subject)
    }
}

struct ReviewBranchCard: View {
    let changes: ReviewChanges
    let status: ReviewBranchStatus
    let pullRequest: PullRequest??
    let repository: String?
    let detail: PullRequestDetail?
    let isAgentLive: Bool
    let createPullRequest: (() -> Void)?
    let showThreads: () -> Void
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let found = pullRequest ?? nil
        let decision = detail?.reviewDecision.flatMap(InboxPullRequest.ReviewDecision.init(rawValue:)) ?? found?.reviewDecision
        VStack(alignment: .leading, spacing: 10) {
            if found == nil, changes.isDefaultBranch || changes.base == nil {
                Text(changes.uncommitted.isEmpty ? "No uncommitted changes on \(changes.branch)" : "Uncommitted changes on \(changes.branch)")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                pushState
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                headline(found)
                Text(verbatim: "\(found?.headRefName ?? changes.branch) → \(found?.baseRefName ?? changes.base ?? "")")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if found != nil {
                    if detail != nil || decision != nil {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { reviewStatus(decision) }
                            VStack(alignment: .leading, spacing: 4) { reviewStatus(decision) }
                        }
                        .font(.caption)
                    }
                    checksRow
                } else {
                    ViewThatFits(in: .horizontal) {
                        facts
                        VStack(alignment: .leading, spacing: 2) { facts }
                    }
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                }
            }
            actions(found)
        }
        .lineLimit(1)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .geometryGroup()
    }

    private func headline(_ found: PullRequest?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if pullRequest != nil {
                HStack(spacing: 8) {
                    if let found {
                        PullRequestStatePill(pullRequest: found)
                        Text(verbatim: "#\(found.number)")
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(Color.secondary)
                    } else {
                        Label("No pull request", systemImage: "arrow.triangle.branch")
                            .labelStyle(CompactLabel())
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.secondary.opacity(0.16), in: .rect(cornerRadius: 4))
                    }
                    Spacer(minLength: 0)
                    if let found { moreMenu(found) }
                }
            }
            if let found {
                Text(found.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .help(found.title)
            } else {
                Text(status.ahead == 0 ? "No commits yet" : "\(status.ahead) \(status.ahead == 1 ? "commit" : "commits")")
                    .font(.headline)
                    .foregroundStyle(.primary)
            }
        }
    }

    @ViewBuilder private var facts: some View {
        if status.behind > 0 {
            Label("\(status.behind) behind", systemImage: "arrow.down")
                .help("\(status.behind) behind \(changes.base ?? "")")
        }
        if let total = changes.total {
            Text("+\(total.additions) −\(total.deletions)")
                .monospacedDigit()
                .help("Changes against \(changes.base ?? ""), uncommitted included")
        }
        if status.ahead > 0 {
            pushState
        }
    }

    @ViewBuilder
    private func reviewStatus(_ decision: InboxPullRequest.ReviewDecision?) -> some View {
        if let decision {
            let tag: (String, Color) = switch decision {
            case .approved: ("Approved", theme.working)
            case .changesRequested: ("Changes requested", theme.closed)
            case .reviewRequired: ("Review required", theme.needsYou)
            }
            Text(tag.0)
                .fontWeight(.semibold)
                .foregroundStyle(tag.1)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(tag.1.opacity(0.16), in: .rect(cornerRadius: 4))
        }
        if let detail {
            let open = detail.unresolvedThreads
            Button(action: showThreads) {
                Label(open == 0 ? "All resolved" : "\(open) open", systemImage: open == 0 ? "checkmark" : "bubble.left")
                    .labelStyle(CompactLabel())
                    .monospacedDigit()
            }
            .buttonStyle(.borderless)
            .foregroundStyle(open == 0 ? theme.working : theme.foreground)
            .disabled(detail.threads.isEmpty)
            .help(detail.threads.isEmpty ? "No review threads" : "Show Review Threads")
        }
    }

    @ViewBuilder private var checksRow: some View {
        if detail?.checks != nil || detail?.changedFiles != nil || detail?.commits != nil || changes.total != nil {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { pullRequestFacts }
                VStack(alignment: .leading, spacing: 4) { pullRequestFacts }
            }
        }
    }

    @ViewBuilder private var pullRequestFacts: some View {
        if let checks = detail?.checks {
            HStack(spacing: 8) {
                if checks.passed > 0 {
                    Label("\(checks.passed)", systemImage: "checkmark.circle.fill").foregroundStyle(theme.working)
                }
                if checks.failed > 0 {
                    Label("\(checks.failed)", systemImage: "xmark.circle.fill").foregroundStyle(theme.closed)
                }
                if checks.running > 0 {
                    Label("\(checks.running)", systemImage: "clock.fill").foregroundStyle(theme.needsYou)
                }
            }
            .labelStyle(CompactLabel())
            .font(.callout.weight(.medium))
            .fixedSize()
            .help("Checks · \(checks.passed) passed, \(checks.failed) failed, \(checks.running) running")
        }
        HStack(spacing: 6) {
            if let files = detail?.changedFiles { Text("\(files) \(files == 1 ? "file" : "files")") }
            if let commits = detail?.commits { Text("\(commits) \(commits == 1 ? "commit" : "commits")") }
            if let total = changes.total {
                Text("+\(total.additions) −\(total.deletions)")
                    .help("Changes against \(changes.base ?? ""), uncommitted included")
            }
        }
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(Color.secondary)
    }

    @ViewBuilder
    private func actions(_ found: PullRequest?) -> some View {
        if let createPullRequest, pullRequest != nil, found == nil, !changes.isDefaultBranch, changes.base != nil, status.ahead > 0 {
            Button("Create Pull Request…", action: createPullRequest)
                .buttonStyle(.berthPrimary)
                .controlSize(.large)
                .disabled(!isAgentLive)
                .help(isAgentLive ? "Paste a prompt asking the agent to push this branch and open a pull request" : "The agent isn’t running in this tab")
        }
    }

    private func moreMenu(_ found: PullRequest) -> some View {
        EllipsisMenu(label: "Pull Request Actions") {
            if let link = found.link {
                RevealMenu(target: .pullRequest(link)) {
                    Button("Copy Number") { copyToPasteboard("#\(found.number)") }
                }
            }
        }
        .padding(.trailing, 2)
    }

    private var pushState: some View {
        Group {
            if let upstream = status.upstream, upstream.ahead > 0 {
                Label("\(upstream.ahead) not pushed", systemImage: "arrow.up")
                    .foregroundStyle(theme.needsYou)
                    .help("\(upstream.ahead) \(upstream.ahead == 1 ? "commit" : "commits") not pushed to \(upstream.name)")
            } else if let upstream = status.upstream, upstream.behind > 0 {
                Label("\(upstream.behind) behind \(upstream.name)", systemImage: "arrow.down")
                    .foregroundStyle(theme.needsYou)
            } else if let upstream = status.upstream {
                Label("Up to date with \(upstream.name)", systemImage: "checkmark")
                    .foregroundStyle(theme.working)
            } else {
                Label(changes.isDefaultBranch || changes.base == nil ? "No upstream" : "Not pushed", systemImage: "arrow.up")
                    .foregroundStyle(theme.needsYou)
                    .help("\(changes.branch) has no upstream branch")
            }
        }
        .labelStyle(CompactLabel())
    }
}
