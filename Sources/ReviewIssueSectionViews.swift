import BerthCore
import SwiftUI

struct ReviewRepositorySource {
    let id: String
    let name: String
    let branch: String?
    let base: String?
    let repository: String
    let model: ReviewModel
    let pullRequests: [PullRequest]

    // swiftlint:disable:next view_computed_collection_transform - a plain value type that lives in a View file, not a view; at most a repository's open pull requests
    var openPullRequests: [PullRequest] { pullRequests.filter { [.open, .draft].contains($0.state) } }

    func link(of pullRequest: PullRequest) -> PullRequestLink {
        PullRequestLink(repository: repository.lowercased(), number: pullRequest.number)
    }

    func row(showing numbers: Set<Int>? = nil, issue: String? = nil) -> ReviewRepoRow {
        let shown = openPullRequests.filter { numbers?.contains($0.number) ?? true }
        let stacked = shown.first.flatMap { $0.headRefName != nil && branch != nil && $0.headRefName != branch ? $0 : nil }
        return ReviewRepoRow(id: ReviewRepoSelection.id(root: id, issue: issue, pullRequest: stacked?.number), name: name, branch: stacked?.headRefName ?? branch, base: stacked == nil ? shown.first?.baseRefName ?? base : stacked?.baseRefName, pullRequests: shown)
    }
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

    var groupsPullRequests: Bool { isStacked && shownRepo == nil && store.task(containing: sessionID) != nil }

    @ViewBuilder
    func stackedCards(_ task: StoredTask) -> some View {
        let sources = repositorySources
        let members = task.sessionIDs.compactMap { store.sessionsByID[$0] }.sorted { $0.lastPrompt > $1.lastPrompt }
        let layout = ReviewIssueSections.layout(
            issues: issueOrder(task),
            repositories: sources.map { source in ReviewIssueSections.Repository(id: source.id, pullRequests: source.openPullRequests.map { ReviewIssueSections.Entry(link: source.link(of: $0), closes: $0.closingIssues.map(\.ref)) }) },
            members: members.map { ReviewIssueSections.Member(id: $0.id, issues: store.issues(of: $0)) }
        )
        let known = knownIssues
        let all = ReviewRepoRow(id: "all", name: "All repos", branch: nil, base: nil, pullRequests: [])
        let picked = store.reviewRepoTabs[task.id] ?? ownRoot
        let firstCard = Dictionary(layout.sections.flatMap { section in section.rows.map { ($0.id, section.id) } }, uniquingKeysWith: { first, _ in first })
        let select = { (id: String) in store.reviewRepoTabs[task.id] = id }
        let menu = { (id: String) in repositoryMenu(ReviewRepoSelection(id).root) }
        VStack(spacing: 6) {
            if showsRepositoryList, !layout.sections.isEmpty {
                ForEach(Array(layout.sections.enumerated()), id: \.element.id) { index, section in
                    let touching = members.filter { section.sessionIDs.contains($0.id) }
                    let cardRows = section.rows.compactMap { row in sources.first { $0.id == row.id }?.row(showing: Set(row.pullRequests.map(\.number)), issue: section.id) }
                    let isOpen = expansion(of: section.id)
                    VStack(spacing: 0) {
                        ReviewTaskHeader(
                            title: section.issue == task.issue ? store.title(of: task) : known[section.issue]?.title ?? "",
                            issue: section.issue,
                            members: touching.isEmpty ? members : touching,
                            currentID: sessionID,
                            pullRequestCount: section.pullRequestCount,
                            repositoryCount: section.repositoryCount,
                            showsRepositories: false,
                            isExpanded: expansionBinding(index == 0 ? task.id : "\(task.id)|\(section.id)"),
                            activate: { store.reveal(.session($0)) },
                            card: isOpen,
                            checks: ReviewIssueSections.combinedChecks(cardRows.flatMap(\.pullRequests).map(\.checks))
                        )
                        if isOpen.wrappedValue {
                            ReviewRepoRows(
                                rows: cardRows,
                                isSelected: { id in
                                    let row = ReviewRepoSelection(id)
                                    return id == picked || (ReviewRepoSelection(picked).issue == nil && row.root == picked && firstCard[row.root] == section.id)
                                },
                                select: select,
                                menu: menu
                            )
                            .padding(.bottom, 4)
                        }
                    }
                    .modifier(ReviewIssueCardChrome())
                }
                ForEach(layout.withoutPullRequests, id: \.key) { ReviewCompactIssueCard(issue: $0, known: known[$0]) }
                let otherFolders = expansion(of: "otherFolders")
                VStack(alignment: .leading, spacing: 0) {
                    if !layout.loose.isEmpty {
                        Button { otherFolders.wrappedValue.toggle() } label: {
                            HStack(spacing: 6) {
                                Text("Other folders")
                                Spacer(minLength: 0)
                                Image(systemName: otherFolders.wrappedValue ? "chevron.down" : "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .accessibilityHidden(true)
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.secondary)
                            .padding(.horizontal, 12)
                            .padding(.top, 8)
                            .padding(.bottom, otherFolders.wrappedValue ? 4 : 8)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(otherFolders.wrappedValue ? "Expanded" : "Collapsed")
                    }
                    if layout.loose.isEmpty || otherFolders.wrappedValue {
                        ReviewRepoRows(rows: layout.loose.compactMap { row in sources.first { $0.id == row.id }?.row() } + [all], isSelected: { $0 == (shownRepo ?? "all") && ReviewRepoSelection(picked).issue == nil }, select: select, menu: menu)
                            .padding(.top, layout.loose.isEmpty ? 4 : 0)
                        ReviewAddFolderMenu { addFolderItems }
                    }
                }
                .modifier(ReviewIssueCardChrome())
            } else {
                VStack(spacing: 0) {
                    taskCard(task)
                    if showsRepositoryList {
                        ReviewRepoRows(rows: sources.map { $0.row() } + [all], isSelected: { $0 == (shownRepo ?? "all") }, select: select, menu: menu)
                        ReviewAddFolderMenu { addFolderItems }
                    }
                }
                .modifier(ReviewIssueCardChrome())
                ForEach(layout.sections, id: \.issue.key) { section in
                    if section.issue != task.issue { ReviewCompactIssueCard(issue: section.issue, known: known[section.issue]) }
                }
                ForEach(layout.withoutPullRequests, id: \.key) { issue in
                    if issue != task.issue { ReviewCompactIssueCard(issue: issue, known: known[issue]) }
                }
            }
        }
        .padding(.horizontal, ReviewInset.fill)
        .padding(.bottom, 8)
    }

    private func expansionBinding(_ key: String) -> Binding<Bool> {
        Binding(get: { store.expandedReviewTasks.contains(key) }, set: { if $0 { store.expandedReviewTasks.insert(key) } else { store.expandedReviewTasks.remove(key) } })
    }

    // swiftlint:disable:next view_computed_collection_transform - follow-up: dedupes the store's and every repository model's pull requests, so it needs a Store-level memo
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

    @ViewBuilder var groupedPullRequestRows: some View {
        let sources = repositorySources
        let task = store.task(containing: sessionID)
        let entries = groupedPullRequestEntries.filter { !isFiltering || $0.entry.pullRequest.title.localizedStandardContains(filterQuery) || "#\($0.entry.id.number)".contains(filterQuery) }
        let origins = store.sessionsByID[sessionID].map(store.issuePullRequestOrigins(of:)) ?? [:]
        let groups = ReviewIssueSections.groups(issues: task.map(issueOrder) ?? [], pullRequests: entries.map { ReviewIssueSections.Entry(link: $0.entry.id, closes: $0.entry.pullRequest.closingIssues.map(\.ref) + (origins[$0.entry.id].map { [$0] } ?? [])) })
        let known = knownIssues
        if groups.isEmpty {
            ReviewScopeEmpty(title: isFiltering ? "No matching pull requests" : "No pull requests", symbol: "arrow.triangle.pull")
        }
        ForEach(groups, id: \.issue?.key) { group in
            let title = group.issue.map { issue in "#\(issue.number) \(issue == task?.issue ? task.map(store.title(of:)) ?? "" : known[issue]?.title ?? "")" } ?? "No issue"
            ReviewSubheading(title: title, count: group.pullRequests.count)
            let members = entries.filter { group.pullRequests.contains($0.entry.id) }
            let chunks = Dictionary(grouping: members, by: \.owner).sorted { $0.key < $1.key }
            ForEach(chunks, id: \.key) { owner, chunk in
                let source = sources.indices.contains(owner) ? sources[owner] : nil
                let root = owner > 0 ? source?.id : nil
                let entries = chunk.map(\.entry).sorted { $0.id.number < $1.id.number }
                ReviewOtherPullRequests(entries: entries, model: source?.model ?? model, changesAsTree: changesAsTree) { bucket in
                    expansion(of: "pullRequests." + bucket, defaultExpanded: bucket != RecentBucket.older.rawValue, root: root)
                }
            }
        }
    }
}
