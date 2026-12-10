import BerthCore
import SwiftUI

struct PullRequestPageBody: View {
    enum Tab: String, CaseIterable {
        case summary = "Summary"
        case timeline = "Timeline"
        case files = "Files"
        case checks = "Checks"
    }

    let model: ItemPageModel
    let page: ItemPage
    @State private var tab = Tab.summary
    @State private var confirmsMerge = false
    @State private var launch = LaunchChoice()
    @State private var notice: String?
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    init(model: ItemPageModel, page: ItemPage) {
        self.model = model
        self.page = page
        #if DEBUG
        _tab = State(initialValue: Snapshot.itemPageTab.flatMap { Tab(rawValue: $0.capitalized) } ?? .summary)
        #endif
    }

    var body: some View {
        let preview = page.preview
        VStack(alignment: .leading, spacing: 16) {
            actions
            if let notice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(theme.closed)
            }
            Picker("Section", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { tab in
                    Text(title(of: tab)).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            switch tab {
            case .summary: summary(preview)
            case .timeline: ItemTimelineView(entries: page.timeline)
            case .files: files
            case .checks: checks(preview.checks)
            }
        }
        .confirmationDialog("Merge pull request #\(preview.number)?", isPresented: $confirmsMerge, titleVisibility: .visible) {
            ForEach(page.mergeMethods.isEmpty ? ItemPage.MergeMethod.allCases : page.mergeMethods, id: \.self) { method in
                Button(method.title) { Task { await model.merge(method) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This merges \(preview.headRefName ?? "the branch") into \(preview.baseRefName ?? "the base branch") on GitHub.")
        }
    }

    private func title(of tab: Tab) -> String {
        switch tab {
        case .summary: tab.rawValue
        case .timeline: "Timeline \(page.timeline.count)"
        case .files: "Files \(page.files.count)"
        case .checks: "Checks \(page.preview.checks?.items.count ?? 0)"
        }
    }

    private var actions: some View {
        let link = PullRequestLink(repository: page.preview.repository, number: page.preview.number)
        let opening = store.opening(of: link)
        let resumes = switch opening {
        case .session, .tab: true
        case .worktree, .noCheckout: false
        }
        return VStack(alignment: .leading, spacing: 6) {
            ItemPageActions(page: page) {
                if page.isOpen {
                    Button("Merge", systemImage: "arrow.triangle.merge") { confirmsMerge = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(page.preview.state == .draft || page.mergeState == .conflicts || model.isSending)
                        .help(page.mergeState.summary ?? "Merge this pull request")
                }
                Button("Check Out", systemImage: "arrow.down.to.line") { Task { notice = await store.checkOutPullRequest(of: page) } }
                    .disabled(!page.isOpen || store.localCheckout(of: page.preview.repository) == nil)
                Button(resumes ? "Resume Session" : "Start Session", systemImage: "play") {
                    store.openPullRequest(link, url: page.preview.url, opening: opening, launch: launch)
                }
                .disabled(!opening.isOpenable)
                .help(opening.isOpenable ? "Start a session on this pull request" : "Berth has no local clone of \(page.preview.repository)")
                if !resumes, opening.isOpenable {
                    LaunchChip(choice: $launch, agents: Store.enabledAgents, store: store)
                }
            }
            if page.isOpen, let summary = page.mergeState.summary {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func summary(_ preview: ItemPreview) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ItemPageSection(title: "Description") { ItemMarkdownView(source: preview.body) }
            if let decision = preview.reviewDecision {
                ItemPageSection(title: "Review decision") {
                    Text(decision == .approved ? "Approved" : decision == .changesRequested ? "Changes requested" : "Review required")
                }
            }
            ItemPageSection(title: "Reviewers") {
                if preview.reviewers.isEmpty { Text("No reviewers").foregroundStyle(.secondary) }
                ForEach(preview.reviewers.enumerated(), id: \.offset) { _, reviewer in
                    let appearance = reviewer.state.appearance(in: theme)
                    HStack(spacing: 6) {
                        Image(systemName: appearance.icon)
                            .foregroundStyle(appearance.color)
                            .accessibilityHidden(true)
                        Text(reviewer.login)
                        Spacer()
                        Text(appearance.label).foregroundStyle(.secondary)
                    }
                }
            }
            ItemPageDetails(page: page)
            let issues = preview.related.filter { !$0.isPullRequest }
            ItemPageSection(title: "Linked issues") {
                if issues.isEmpty { Text("No linked issues").foregroundStyle(.secondary) }
                ForEach(issues.enumerated(), id: \.offset) { _, issue in
                    ItemRelatedRow(item: issue)
                }
            }
        }
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("^[\(page.files.count) changed file](inflect: true), +\(page.files.reduce(0) { $0 + $1.additions }) -\(page.files.reduce(0) { $0 + $1.deletions })")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Open Diff in Review", systemImage: "plus.forwardslash.minus") { openDiff(path: nil) }
                    .controlSize(.small)
            }
            ForEach(page.files, id: \.path) { file in
                Button { openDiff(path: file.path) } label: {
                    HStack(spacing: 8) {
                        Text(file.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text("+\(file.additions)").foregroundStyle(theme.working)
                        Text("-\(file.deletions)").foregroundStyle(theme.closed)
                    }
                    .font(.callout.monospacedDigit())
                    .padding(.vertical, 3)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func openDiff(path: String?) {
        Task { notice = await store.openPullRequestDiff(of: page, path: path) }
    }

    private func checks(_ checks: ItemChecks?) -> some View {
        let items = (checks?.items ?? []).sorted { ($0.outcome == .failed ? 0 : 1) < ($1.outcome == .failed ? 0 : 1) }
        return VStack(alignment: .leading, spacing: 8) {
            if items.isEmpty { Text("No checks").foregroundStyle(.secondary) }
            ForEach(items.enumerated(), id: \.offset) { _, check in
                let appearance = check.outcome.appearance(in: theme)
                HStack(spacing: 6) {
                    Image(systemName: appearance.icon)
                        .foregroundStyle(appearance.color)
                        .accessibilityHidden(true)
                    Text(check.name).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(appearance.label).foregroundStyle(.secondary)
                }
                .font(.callout)
            }
        }
    }
}

struct ItemPageDetails: View {
    let page: ItemPage
    @AppStorage(ProjectsModel.enabledKey) private var projectsEnabled = false

    var body: some View {
        let preview = page.preview
        if !preview.labels.isEmpty {
            ItemPageSection(title: "Labels") {
                FlowLayout {
                    ForEach(preview.labels, id: \.name) { ItemLabelChip(label: $0) }
                }
            }
        }
        ItemPageSection(title: "Assignees") {
            if preview.assignees.isEmpty { Text("No one assigned").foregroundStyle(.secondary) }
            ForEach(preview.assignees, id: \.self) { login in
                HStack(spacing: 6) {
                    ItemPreviewAvatar(login: login, size: 16)
                    Text(login)
                }
            }
        }
        if projectsEnabled, !page.projectStatuses.isEmpty {
            ItemPageSection(title: "Project status") {
                ForEach(page.projectStatuses.enumerated(), id: \.offset) { _, status in
                    HStack {
                        Text(status.project)
                        Spacer()
                        Text(status.status ?? "No status").foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct ItemRelatedRow: View {
    let item: ItemPreview.Related
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let path = item.isPullRequest ? "pull" : "issues"
        let color: Color = switch item.state.uppercased() {
        case "OPEN": theme.working
        case "MERGED", "COMPLETED": theme.merged
        case "CLOSED": item.isPullRequest ? theme.closed : .secondary
        default: .secondary
        }
        Button {
            if let url = URL(string: "https://github.com/\(item.repository)/\(path)/\(item.number)") { store.openLink(url) }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(verbatim: "#\(item.number)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text(item.title).lineLimit(1)
                Spacer(minLength: 4)
                Text(item.state.capitalized.replacing("_", with: " ")).foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .accessibilityLabel("\(item.title), \(item.repository) #\(String(item.number)), \(item.state.capitalized)")
    }
}

struct ItemTimelineView: View {
    let entries: [ItemPage.TimelineEntry]
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if entries.isEmpty { Text("No activity yet").foregroundStyle(.secondary) }
            ForEach(entries) { entry in
                switch entry.kind {
                case let .comment(body): card(entry, icon: "bubble.left", title: "commented", body: body, tint: nil)

                case let .review(state, body):
                    let appearance = state?.appearance(in: theme)
                    card(entry, icon: appearance?.icon ?? "text.bubble", title: appearance.map { $0.label.lowercased() } ?? "reviewed", body: body, tint: appearance?.color)

                case let .commit(sha, headline): line(entry, icon: "smallcircle.filled.circle", text: "\(sha) \(headline)")

                case let .event(text): line(entry, icon: "circle.fill", text: text)
                }
            }
        }
        .font(.callout)
    }

    private func card(_ entry: ItemPage.TimelineEntry, icon: String, title: String, body: String, tint: Color?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundStyle(tint ?? .secondary)
                    .accessibilityHidden(true)
                Text(entry.author ?? "ghost").fontWeight(.semibold)
                Text(title).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                age(entry)
            }
            .font(.caption)
            if !body.isEmpty { ItemMarkdownView(source: body) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.foreground.opacity(0.06), in: .rect(cornerRadius: 8))
    }

    private func line(_ entry: ItemPage.TimelineEntry, icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 6))
                .foregroundStyle(.secondary)
                .frame(width: 12)
                .accessibilityHidden(true)
            Text(entry.author.map { "\($0) \(text)" } ?? text)
                .lineLimit(2)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            age(entry)
        }
        .font(.caption)
    }

    @ViewBuilder
    private func age(_ entry: ItemPage.TimelineEntry) -> some View {
        if let date = entry.date {
            Text(date.formatted(.relative(presentation: .numeric)))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

struct IssuePageBody: View {
    let model: ItemPageModel
    let page: ItemPage
    @State private var launch = LaunchChoice()
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let preview = page.preview
        let issue = IssueRef(repository: preview.repository, number: preview.number)
        let sessions = store.sessions(workingOn: issue)
        let berthLinked = (store.issueLinks.links(of: issue) ?? []).map { link in
            let known = store.linkedPullRequests[link]
            return ItemPreview.Related(repository: link.repository, number: link.number, title: known?.title ?? "Pull request #\(link.number)", isPullRequest: true, state: known?.state.rawValue ?? "Open")
        }
        let pullRequests = ItemPreview.merging(preview.related, pullRequests: berthLinked).filter(\.isPullRequest)
        VStack(alignment: .leading, spacing: 16) {
            ItemPageActions(page: page) {
                Button(sessions.isEmpty ? "Start Session" : "Resume Session", systemImage: "play") {
                    store.openIssueSession(issue, url: preview.url, role: nil, linked: [], launch: launch)
                }
                .disabled(sessions.isEmpty && store.localCheckout(of: preview.repository) == nil)
                .help(store.localCheckout(of: preview.repository) == nil && sessions.isEmpty ? "Berth has no local clone of \(preview.repository)" : "Work on this issue in a session")
                if sessions.isEmpty, store.localCheckout(of: preview.repository) != nil {
                    LaunchChip(choice: $launch, agents: Store.enabledAgents, store: store)
                }
            }
            ItemPageSection(title: "Description") { ItemMarkdownView(source: preview.body) }
            ItemPageDetails(page: page)
            ItemPageSection(title: "Linked pull requests") {
                if pullRequests.isEmpty { Text("No linked pull requests").foregroundStyle(.secondary) }
                ForEach(pullRequests.enumerated(), id: \.offset) { _, item in
                    ItemRelatedRow(item: item)
                }
            }
            ItemPageSection(title: "Sessions and folders") {
                if sessions.isEmpty { Text("No session is working on this issue").foregroundStyle(.secondary) }
                ForEach(sessions) { session in
                    Button {
                        store.activate(.session(session.id))
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "folder")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(session.title).lineLimit(1)
                                Text(URL(filePath: session.cwd).lastPathComponent + (session.branch.map { " on \($0)" } ?? ""))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            ItemPageSection(title: "Activity") { ItemTimelineView(entries: page.timeline) }
        }
    }
}
