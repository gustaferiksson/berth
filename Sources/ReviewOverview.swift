import BerthCore
import BerthUI
import SwiftUI

struct ReviewRepositorySource {
    let id: String
    let name: String
    let branch: String?
    let base: String?
    let repository: String
    let model: ReviewModel
    let pullRequests: [PullRequest]
}

extension ReviewFileList {
    var repositorySources: [ReviewRepositorySource] {
        let own = ReviewRepositorySource(id: ownRoot, name: URL(filePath: ownRoot).lastPathComponent, branch: model.changes?.branch, base: model.changes.flatMap { pullRequestBase($0, root: nil) }, repository: store.repositories[RepositoryRoot.resolve(ownRoot)].flatMap(\.self) ?? ownRoot, model: model, pullRequests: store.pullRequests(inRoot: nil, of: sessionID, branch: model.changes?.branch))
        let others = extras.map { extra in
            ReviewRepositorySource(id: extra.repository.root, name: extra.repository.name, branch: extra.model.branch, base: extra.model.changes.flatMap { pullRequestBase($0, root: extra.repository.root) } ?? extra.model.cachedSummary?.base, repository: store.repositories[RepositoryRoot.resolve(extra.repository.root)].flatMap(\.self) ?? extra.repository.root, model: extra.model, pullRequests: store.pullRequests(inRoot: extra.repository.root, of: sessionID, branch: extra.model.branch))
        }
        return [own] + others
    }

    func issueOrder(_ task: StoredTask) -> [IssueRef] {
        [task.issue].compactMap(\.self) + otherIssues(besides: task.issue).map(\.ref)
    }

    var knownIssues: [IssueRef: ClosingIssue] {
        let pullRequests = store.pullRequests.values.compactMap(\.self) + store.linkedPullRequests.values
        return Dictionary(pullRequests.flatMap(\.closingIssues).map { ($0.ref, $0) }) { first, _ in first }
    }

    var groupedPullRequestEntries: [(entry: ReviewPullRequest, owner: Int)] {
        let sources = repositorySources
        let fromRepositories = sources.enumerated().flatMap { index, source in
            source.pullRequests.map { (entry: ReviewPullRequest(pullRequest: $0, repository: source.repository, root: source.model.changes?.root ?? source.id), owner: index) }
        }
        let shown = (store.sessionReviewPullRequests(of: sessionID, changes: nil, excluding: nil) + store.issueReviewPullRequests(of: sessionID, excluding: nil)).map { entry in
            (entry: entry, owner: sources.firstIndex { $0.model.changes?.root == entry.location.root || $0.id == entry.location.root } ?? 0)
        }
        var seen: Set<PullRequestLink> = []
        return (fromRepositories + shown).filter { seen.insert($0.entry.id).inserted }
    }

    var isOverview: Bool { store.task(containing: sessionID) != nil && shownRepo == nil }

    @ViewBuilder
    func overviewRows(_ task: StoredTask) -> some View {
        let sources = repositorySources
        let entries = groupedPullRequestEntries
        let owners = Dictionary(entries.map { ($0.entry.id, $0.owner) }) { first, _ in first }
        let known = knownIssues
        let members = task.sessionIDs.compactMap { store.sessionsByID[$0] }
        let origins = store.sessionsByID[sessionID].map(store.issuePullRequestOrigins(of:)) ?? [:]
        let groups = ReviewIssueSections.groups(issues: issueOrder(task), pullRequests: entries.map { ReviewIssueSections.Entry(link: $0.entry.id, closes: $0.entry.pullRequest.closingIssues.map(\.ref) + (origins[$0.entry.id].map { [$0] } ?? [])) })
        let issues = (issueOrder(task) + groups.compactMap(\.issue)).reduce(into: [IssueRef]()) { issues, issue in
            if !issues.contains(issue) { issues.append(issue) }
        }
        let pullRequests = { (issue: IssueRef?) in
            groups.first { $0.issue == issue }.map { group in entries.map(\.entry).filter { group.pullRequests.contains($0.id) } } ?? []
        }
        let showsRepository = Set(entries.map(\.entry.id.repository)).count > 1
        let open = { (entry: ReviewPullRequest) in drill(into: entry, owner: owners[entry.id] ?? 0, of: task, sources: sources) }
        let loose = pullRequests(nil)
        ForEach(Array(issues.enumerated()), id: \.element.key) { index, issue in
            if index == 1 {
                ReviewSubheading(title: "Other issues", count: issues.count - 1)
            }
            ReviewOverviewIssueCard(
                issue: issue,
                known: known[issue],
                title: issue == task.issue ? store.title(of: task) : known[issue]?.title ?? "",
                sessionCount: members.count { store.issues(of: $0).contains(issue) },
                isPrimary: index == 0,
                pullRequests: ReviewOverviewPullRequestRows(entries: pullRequests(issue), model: model, showsRepository: showsRepository, open: open)
            )
            .reviewRow(bottom: 6)
        }
        if !loose.isEmpty {
            ReviewSubheading(title: "Other pull requests", count: loose.count)
            ReviewOverviewPullRequestRows(entries: loose, model: model, showsRepository: showsRepository, open: open)
                .padding(.vertical, 4)
                .modifier(ReviewIssueCardChrome())
                .reviewRow(bottom: 6)
        }
        ReviewSubheading(title: "Repositories", count: sources.count)
        VStack(spacing: 0) {
            ForEach(sources, id: \.id) { source in
                ReviewOverviewRepositoryRow(source: source) { store.reviewRepoTabs[task.id] = source.id }
                    .contextMenu { repositoryMenu(source.id) }
            }
            ReviewAddFolderMenu { addFolderItems }
        }
        .padding(.top, 4)
        .modifier(ReviewIssueCardChrome())
        .reviewRow(bottom: 8)
    }

    private func drill(into entry: ReviewPullRequest, owner: Int, of task: StoredTask, sources: [ReviewRepositorySource]) {
        let source = sources.indices.contains(owner) ? sources[owner] : nil
        let root = source?.id ?? ownRoot
        let isCheckout = entry.pullRequest.headRefName != nil && source?.branch == entry.pullRequest.headRefName && source?.repository.lowercased() == entry.id.repository
        store.reviewRepoTabs[task.id] = isCheckout ? root : ReviewRepoSelection.id(root: root, pullRequest: entry.id.number)
    }
}

struct ReviewOverviewIssueCard: View {
    let issue: IssueRef
    let known: ClosingIssue?
    let title: String
    let sessionCount: Int
    let isPrimary: Bool
    let pullRequests: ReviewOverviewPullRequestRows
    @State private var preview: ItemPreview?
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let state = preview?.issueState ?? known?.state ?? store.state(of: issue)
        let color = state.color(in: theme)
        let shownTitle = title.isEmpty ? preview?.title ?? issue.repository : title
        VStack(alignment: .leading, spacing: 0) {
            Button {
                store.reveal(.issue(issue))
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Label { Text(state.title) } icon: { OcticonImage(Octicon(state)) }
                            .labelStyle(CompactLabel())
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(color)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(color.opacity(0.16), in: PillKind.issue.shape)
                        Text(verbatim: "#\(issue.number)")
                            .monospacedDigit()
                        if sessionCount > 0 {
                            Text("^[\(sessionCount) session](inflect: true)")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(theme.secondary)
                    Text(shownTitle)
                        .font(isPrimary ? .headline : .callout.weight(.semibold))
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help("Show issue \(issue.repository)#\(String(issue.number))")
            .contextMenu { RevealMenu(.issue(issue)) }
            if !pullRequests.entries.isEmpty {
                Divider()
                    .padding(.horizontal, 10)
                pullRequests
                    .padding(.vertical, 4)
            }
        }
        .modifier(ReviewIssueCardChrome())
        .task(id: issue) {
            preview = nil
            guard title.isEmpty, let url = issue.url, let reference = ItemReference(url: url) else { return }

            let loaded = await ItemPreviewCache.shared.preview(for: reference)
            if !Task.isCancelled { preview = loaded }
        }
    }
}

struct ReviewOverviewPullRequestRows: View {
    let entries: [ReviewPullRequest]
    let model: ReviewModel
    let showsRepository: Bool
    let open: (ReviewPullRequest) -> Void
    @State private var showsOlder = false
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let active = entries.filter { [.open, .draft].contains($0.pullRequest.state) }
        let finished = entries.filter { ![.open, .draft].contains($0.pullRequest.state) }
            .sorted { ($0.pullRequest.closedAt ?? .distantPast, $0.id.number) > ($1.pullRequest.closedAt ?? .distantPast, $1.id.number) }
        let recent = finished.prefix(max(3 - active.count, 0))
        let older = finished.dropFirst(recent.count)
        let merged = older.count { $0.pullRequest.state == .merged }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(active + recent) { entry in
                ReviewOverviewPullRequestRow(entry: entry, model: model, showsRepository: showsRepository) { open(entry) }
            }
            if !older.isEmpty {
                Button { showsOlder.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showsOlder ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .frame(width: 16)
                            .accessibilityHidden(true)
                        Text([merged > 0 ? "\(merged) merged" : nil, older.count > merged ? "\(older.count - merged) closed" : nil].compactMap(\.self).joined(separator: ", "))
                        Spacer(minLength: 0)
                    }
                    .font(.caption)
                    .foregroundStyle(theme.secondary)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 26)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityValue(showsOlder ? "Expanded" : "Collapsed")
                if showsOlder {
                    ForEach(Array(older)) { entry in
                        ReviewOverviewPullRequestRow(entry: entry, model: model, showsRepository: showsRepository) { open(entry) }
                    }
                }
            }
        }
    }
}

private struct ReviewOverviewPullRequestRow: View {
    let entry: ReviewPullRequest
    let model: ReviewModel
    let showsRepository: Bool
    let open: () -> Void
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let pullRequest = entry.pullRequest
        let decision = pullRequest.state == .open ? pullRequest.reviewDecision?.reviewAppearance(in: theme) : nil
        Button(action: open) {
            HStack(spacing: 8) {
                OcticonImage(Octicon(pullRequest.state))
                    .foregroundStyle(pullRequest.state.color(in: theme))
                    .frame(width: 16)
                    .accessibilityLabel(pullRequest.state.rawValue)
                VStack(alignment: .leading, spacing: 1) {
                    Text(pullRequest.title)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(verbatim: "#\(entry.id.number)")
                            .monospacedDigit()
                        if showsRepository, let repository = entry.id.repository.split(separator: "/").last {
                            Text(verbatim: String(repository))
                                .foregroundStyle(theme.merged.opacity(0.85))
                        }
                        if let decision {
                            Text(verbatim: decision.label)
                                .foregroundStyle(decision.color)
                        } else if pullRequest.state != .open {
                            Text(verbatim: pullRequest.state.rawValue)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(theme.secondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 4)
                ReviewFileStats(additions: pullRequest.additions, deletions: pullRequest.deletions)
                    .font(.caption)
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(pullRequest.title)
        .modifier(ItemPreviewTrigger(reference: ItemReference(url: pullRequest.url), placement: .review, store: store))
        .contextMenu { ReviewPullRequestActions(entry: entry, model: model) }
    }
}

private struct ReviewOverviewRepositoryRow: View {
    let source: ReviewRepositorySource
    let open: () -> Void
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let changes = source.model.changes
        Button(action: open) {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .foregroundStyle(theme.secondary)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(source.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    ReviewBranchCaption(branch: source.branch, base: source.base)
                }
                Spacer(minLength: 4)
                if let changes {
                    let total = changes.total
                    ReviewFileStats(additions: total?.additions ?? changes.uncommitted.compactMap(\.additions).reduce(0, +), deletions: total?.deletions ?? changes.uncommitted.compactMap(\.deletions).reduce(0, +))
                        .font(.caption)
                } else if let fileCount = source.model.fileCount {
                    Text(verbatim: fileCount == 1 ? "1 file" : "\(fileCount) files")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.secondary)
                    .accessibilityHidden(true)
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Show \(source.name)")
    }
}
