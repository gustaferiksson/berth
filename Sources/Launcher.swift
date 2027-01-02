import AppKit
import BerthCore
import BerthUI
import Foundation
import GhosttyTerminal
import SwiftUI
import UniformTypeIdentifiers

enum LauncherMode {
    case newSession, newProject, search, palette, pullRequests, showPullRequestInReview, issues, projects

    var listsFolders: Bool { self == .newSession || self == .newProject }

    var hasItemActions: Bool {
        switch self {
        case .newSession, .newProject, .pullRequests, .showPullRequestInReview, .issues, .projects: true
        case .search, .palette: false
        }
    }
}

struct Launcher: View {
    struct Folder: Hashable {
        let path: String
        let sessions: Int
        let lastActivity: Date?
    }

    let mode: LauncherMode

    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme
    @AppStorage(GeneralSettings.worktreeKey) private var startsInWorktreeHere = false
    @AppStorage(ProjectsModel.allowsEditingKey) private var allowsProjectEditing = false
    @State private var query: String
    @State private var highlighted = 0
    @State private var actionsAnchor = NSView()
    @State private var machine: String?
    @State private var folders: [Folder] = []
    @State private var matches: [Folder] = []
    @State private var hasKnownFolders = false
    @State private var typedFolderPaths: Set<String> = []
    @State private var creatingProject: String?
    @State private var newProjectFailure: String?
    @State private var hits: [SearchHit] = []
    @State private var searchedQuery = ""
    @State private var resultsHeight = 0.0
    @State private var isBrowsing = false
    @State private var missingCheckout: InboxPullRequest?
    @AppStorage(ProjectsModel.mineOnlyKey) private var mineOnly = false
    @State private var missingProjectItem: ProjectItem?
    @State private var selectedIssue: InboxIssue?
    @State private var opensEachPullRequest = false
    @State private var issueLookup: (reference: IssueReference, result: Result<[LinkedPullRequest], IssuePullRequests.LookupError>)?
    @State private var issueOpenFailures: Set<PullRequestLink> = []
    @Binding private var previousScope: LauncherMode?

    init(mode: LauncherMode, query: String, previousScope: Binding<LauncherMode?>) {
        self.mode = mode
        _previousScope = previousScope
        _query = State(initialValue: query)
    }

    private static let visibleMatches = 6

    private var scopes: [(mode: LauncherMode, title: String)] {
        let base: [(mode: LauncherMode, title: String)] = [(.newSession, "Folders"), (.pullRequests, "Pull Requests"), (.issues, "Issues")]
        return store.projects.isEnabled ? base + [(.projects, "Project")] : base
    }

    private var launch: LaunchChoice { store.launcherLaunch }

    private var highlightedFolder: Folder? { matches.indices.contains(highlighted) ? matches[highlighted] : nil }

    private var connection: MachineConnection? {
        mode == .newProject ? highlightedFolder.flatMap { store.machines.connection(for: $0.path) } : store.machines.connections.first { $0.machine.name == machine }
    }

    private var folderMacs: [MachineConnection?] {
        mode == .newProject ? [nil] + store.machines.connections.filter { $0.state == .connected && $0.changesProjects } : [connection].filter { $0?.state ?? .connected == .connected }
    }

    private var startsInWorktree: Bool { connection?.launchOptions?.startsInWorktree ?? startsInWorktreeHere }

    private var otherAgents: [Agent] {
        store.launchAgents(on: connection).filter { $0 != launch.agent }
    }

    private func startsWorktree(_ link: PullRequestLink) -> Bool {
        if case .worktree = store.opening(of: link) { return true }

        return false
    }

    private func startsSession(pullRequest: InboxPullRequest?, issue: InboxIssue?, linked: [LinkedPullRequest]) -> Bool {
        if mode == .newSession { return true }

        if mode == .newProject { return store.launchAgents(on: connection).count > 1 && highlightedFolder.flatMap { project(at: $0.path) } == nil }

        if issueReference != nil { return linked.isEmpty || linked.contains { startsWorktree($0.link) } }

        if mode == .issues { return issue.map { store.existingIssueSession(IssueRef(repository: $0.repository, number: $0.number)) == nil } ?? false }

        if mode == .projects {
            guard let item = highlightedProject, item.kind == .pullRequest, let repository = item.repository, let number = item.number else { return false }

            return startsWorktree(PullRequestLink(repository: repository, number: number))
        }

        return mode == .pullRequests && pullRequest.map { startsWorktree(PullRequestLink(repository: $0.repository, number: $0.number)) } == true
    }

    private var nextScope: LauncherMode? {
        guard let index = scopes.firstIndex(where: { $0.mode == mode }) else { return nil }

        return scopes[(index + 1) % scopes.count].mode
    }

    private var issueReference: IssueReference? {
        guard mode == .pullRequests || mode == .issues || (mode == .projects && selectedIssue != nil) else { return nil }

        return IssueReference.parse(selectedIssue?.id ?? query)
    }

    private var issueResult: Result<[LinkedPullRequest], IssuePullRequests.LookupError>? {
        guard let issueReference else { return nil }

        return issueLookup?.reference == issueReference ? issueLookup?.result : nil
    }

    private var rankedIssues: (issues: [InboxIssue], older: Int) {
        guard mode == .issues, issueReference == nil else { return ([], 0) }

        return IssueInbox.rank(query, in: IssueInbox.withReviewRequests(store.issueInbox ?? [], pullRequests: store.inbox ?? []), now: .now)
    }

    private var showsPullRequests: Bool { mode == .pullRequests || mode == .showPullRequestInReview }

    private var pastedPullRequest: PullRequestLink? {
        guard mode == .showPullRequestInReview else { return nil }

        return PullRequestLink.parse(query.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var rankedPullRequests: (pullRequests: [InboxPullRequest], older: Int) {
        guard showsPullRequests, issueReference == nil, pastedPullRequest == nil else { return ([], 0) }

        return PullRequestInbox.rank(query, in: (store.inbox ?? []).filter { store.launcherRole == nil || $0.role == store.launcherRole }, now: .now)
    }

    private var projectSections: [ProjectSection] {
        guard mode == .projects, issueReference == nil else { return [] }

        let boards = store.projects.selectedBoards
        let login = store.projects.viewerLogin
        let titles = Dictionary(boards.map { ($0.project.id, $0.project.title) }) { first, _ in first }
        let groups = boards.flatMap { $0.groups(query: query, mineOnly: mineOnly, login: login) }
        let names = groups.map(\.statusName).reduce(into: [String]()) { names, name in
            if !names.contains(name) { names.append(name) }
        }
        return (names.filter { $0 != ProjectBoard.noStatusName } + names.filter { $0 == ProjectBoard.noStatusName }).map { name in
            let matching = groups.filter { $0.statusName == name }
            let items = matching.flatMap(\.items).sorted { left, right in
                let leftMine = left.assignees.contains { $0.caseInsensitiveCompare(login) == .orderedSame }
                let rightMine = right.assignees.contains { $0.caseInsensitiveCompare(login) == .orderedSame }
                return leftMine != rightMine ? leftMine : (left.updatedAt ?? .distantPast) > (right.updatedAt ?? .distantPast)
            }
            let total = items.count + matching.reduce(0) { $0 + $1.hiddenCount }
            let title = total > items.count ? "\(name), latest \(items.count)" : name
            return ProjectSection(name: name, title: title, total: total, items: items, projectTitles: boards.count > 1 ? titles : [:])
        }
    }

    private var projectColumn: String? {
        let sections = projectSections
        return sections.contains { $0.name == store.projects.launcherColumn } ? store.projects.launcherColumn : nil
    }

    private var projectEntries: [ProjectEntry] {
        let column = projectColumn
        return projectSections.filter { column == nil || $0.name == column }.flatMap { section in
            section.items.enumerated().map { index, item in
                ProjectEntry(header: index == 0 ? section.title : nil, count: section.total, project: section.projectTitles[item.projectID], item: item)
            }
        }
    }

    private var highlightedProject: ProjectItem? {
        let entries = projectEntries
        return entries.indices.contains(highlighted) ? entries[highlighted].item : nil
    }

    private var highlightedIssue: InboxIssue? {
        let issues = rankedIssues.issues
        return issues.indices.contains(highlighted) ? issues[highlighted] : nil
    }

    private var scopeGlyph: LauncherGlyph {
        switch mode {
        case .newSession, .newProject: "folder"
        case .pullRequests, .showPullRequestInReview: .octicon(.pullRequest)
        case .issues: .octicon(.issueOpened)
        case .projects: "checklist"
        case .palette: "command"
        case .search: "magnifyingglass"
        }
    }

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let target = highlightedFolder
        let issue = issueReference
        let linked = ((try? issueResult?.get()) ?? []).map { (pullRequest: $0, opening: store.opening(of: $0.link)) }
        let ranked = rankedPullRequests
        let issues = rankedIssues
        let pullRequest = ranked.pullRequests.indices.contains(highlighted) ? ranked.pullRequests[highlighted] : nil
        let issueRow = issues.issues.indices.contains(highlighted) ? issues.issues[highlighted] : nil
        let primary = mode.hasItemActions ? primaryAction(folder: target, pullRequest: pullRequest, issue: issueRow, openable: linked.count { $0.opening.isOpenable }) : nil
        let count = switch mode {
        case .newSession, .newProject: matches.count
        case .pullRequests, .showPullRequestInReview: pastedPullRequest == nil ? ranked.pullRequests.count : 1
        case .issues: issues.issues.count
        case .search: hits.count
        case .projects: projectEntries.count
        default: 0
        }
        LauncherPanel(searchGlyph: mode.hasItemActions ? nil : scopeGlyph) {
            LauncherQueryField(text: $query, prompt: [LauncherMode.newSession: "Search folders or type a path", .newProject: "Folder for the project", .pullRequests: "Search pull requests or paste an issue", .showPullRequestInReview: "Search pull requests or paste a PR URL", .issues: "Search or paste an issue", .projects: "Search project items"][mode] ?? "Search all sessions") { key in
                switch key {
                case .down: return move(by: 1, in: count)
                case .up: return move(by: -1, in: count)
                case .tab: return cycleScope()
                case .space: return ItemPreviewPanel.shared.toggleInLauncher(url: pullRequest?.url ?? issueRow?.url, store: store, theme: theme)
                case .escape: exit()
                case let .submit(flags):
                    if !submitShortcut(flags, pullRequest: pullRequest) { submit() }
                }
                return true
            }
            .onChange(of: store.launcherQuery) {
                guard store.launcherMode == mode, !store.launcherQuery.isEmpty else { return }

                query += store.launcherQuery
                store.launcherQuery = ""
            }
            .modifier(LauncherItemPreview(url: pullRequest?.url ?? issueRow?.url, highlighted: highlighted, store: store))
            .onChange(of: store.projects.columnSteps) { old, new in
                let columns = [nil] + projectSections.map { Optional($0.name) }
                let index = columns.firstIndex(of: store.projects.launcherColumn) ?? 0
                store.projects.launcherColumn = columns[((index + new - old) % columns.count + columns.count) % columns.count]
                highlighted = 0
            }
            .onChange(of: query) {
                highlighted = 0
                selectedIssue = nil
                newProjectFailure = nil
                matches = rankedFolders()
                #if DEBUG
                store.probeLauncherQuery = query
                #endif
                guard mode == .newSession, query.hasPrefix("#") else { return }

                previousScope = mode
                store.launcherQuery = String(query.dropFirst())
                store.launcherMode = .pullRequests
            }
        } results: {
            if mode.hasItemActions { Divider() }
            if nextScope != nil || mode == .newProject {
                HStack(spacing: 8) {
                    if mode == .newProject {
                        Text("New Project")
                            .font(.subheadline.weight(.medium))
                            .frame(height: 32)
                            .accessibilityAddTraits(.isHeader)
                    } else {
                        LauncherScopePicker(scopes: scopes, selection: mode, previousSelection: previousScope, select: switchScope)
                            .layoutPriority(2)
                    }
                    Spacer()
                    if let role = store.launcherRole, mode == .pullRequests, issue == nil {
                        Button { store.launcherRole = nil } label: {
                            Label(role.title, systemImage: "xmark")
                                .font(.caption.weight(.medium))
                                .imageScale(.small)
                                .padding(.horizontal, 10)
                                .frame(height: 24)
                                .background(theme.foreground.opacity(0.09), in: .capsule)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.plain)
                        .help("Show all pull requests")
                    }
                    if mode == .projects, issue == nil { mineChip }
                    if mode == .newSession, !store.machines.connections.isEmpty { machineMenu }
                    if startsSession(pullRequest: pullRequest, issue: issueRow, linked: linked.map(\.pullRequest)) {
                        LaunchChip(choice: Binding(get: { store.launcherLaunch }, set: { store.launcherLaunch = $0 }), agents: store.launchAgents(on: connection), store: store, connection: connection, choosesModel: mode != .newProject)
                    }
                    if mode.listsFolders, machine == nil { browseButton }
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 12)
            }
            if mode == .projects, issue == nil {
                ProjectColumnBar(columns: projectSections.map { ($0.name, $0.total) }, selection: projectColumn) { name in
                    store.projects.launcherColumn = name
                    highlighted = 0
                }
            }
            if !mode.hasItemActions { Divider() }
            VStack(spacing: 0) {
                if mode.listsFolders {
                    folderList(matches)
                } else {
                    results(pullRequests: ranked, issues: issues, issue: issue, linked: linked)
                }
                if let pullRequest, missingCheckout == pullRequest {
                    Divider()
                    checkoutNotice(repository: pullRequest.repository, url: pullRequest.url)
                }
                if mode == .projects { projectNotices }
                if mode == .newProject { newProjectNotice }
            }
        } footer: {
            if mode.hasItemActions {
                commandFooter(primary: primary, folder: target, pullRequest: pullRequest, issue: issueRow)
            } else {
                HStack(spacing: 8) {
                    LauncherKeyHint("↩", "Open")
                    LauncherKeyHint("↑↓", "Session")
                    Spacer(minLength: 0)
                    if mode == .search, let indexing = store.searchIndexing {
                        Text("Indexing \(indexing.done)/\(indexing.total)")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    LauncherKeyHint("esc", "Close")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            }
        }
        .onChange(of: store.launcherActionsShown) {
            guard store.launcherActionsShown else { return }

            Task { showActionMenu() }
        }
        .onChange(of: highlighted) {
            newProjectFailure = nil
            #if DEBUG
            Snapshot.launcherSelection = highlighted
            #endif
        }
        .onDisappear { store.launcherActionsShown = false }
        .onAppear {
            store.launcherActionsShown = false
            store.launcherLaunch = LaunchChoice()
            #if DEBUG
            store.probeLauncherQuery = query
            store.probeLauncherIssue = nil
            #endif
            store.launcherQuery = ""
            if mode == .search { store.updateSearchIndex() }
            if showsPullRequests { store.refreshInbox() }
            if mode == .issues {
                store.refreshIssueInbox()
                store.refreshInbox()
            }
            if mode == .projects { store.projects.refresh() }
            if showsPullRequests || mode == .issues || mode == .projects { store.refreshLocalClones() }
        }
        .onChange(of: store.launcherFolders, initial: true) {
            guard mode.listsFolders, !hasKnownFolders else { return }

            let known = store.launcherFolders
            hasKnownFolders = !known.isEmpty
            if mode == .newProject {
                folders = projectFolders(from: known)
                matches = rankedFolders()
                return
            }
            let current = store.checkout(of: store.currentCwd)
            let isPromoted = current != FileManager.default.homeDirectoryForCurrentUser.path
                && (known.contains { $0.path == current } || store.existingPaths.contains(current))
            let promoted = isPromoted ? [known.first { $0.path == current } ?? Folder(path: current, sessions: 0, lastActivity: nil)] : []
            folders = promoted + known.filter { $0.path != promoted.first?.path }
            matches = rankedFolders()
        }
        .onChange(of: folderMacs.map { $0?.machine.name }) { matches = rankedFolders() }
        .onChange(of: connection?.machine.name) {
            guard mode == .newProject, !store.launchAgents(on: connection).contains(launch.agent) else { return }

            store.launcherLaunch = LaunchChoice(agent: store.defaultAgent(on: connection), on: connection)
        }
        .task(id: mode == .newSession ? store.currentCwd : nil) { await probeCurrentFolder() }
        .task(id: mode.listsFolders ? query : "") { await probeTypedFolders() }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }

            await search()
        }
        .task(id: issue) {
            guard let issue else { return }

            issueLookup = nil
            issueOpenFailures = []
            guard let result = await lookup(issue), !Task.isCancelled, issueReference == issue else { return }

            let linked = try? result.get()
            if let selectedIssue, let linked {
                let needsCheckout = ([selectedIssue.repository] + linked.map(\.link.repository)).allSatisfy { store.localCheckout(of: $0) == nil }
                if needsCheckout { await store.waitForLocalClones() }
                guard !Task.isCancelled, issueReference == issue else { return }
            }

            issueLookup = (issue, result)
            if selectedIssue != nil, let linked { openIssueResult(linked) }
        }
        .onChange(of: store.searchIndexVersion) { Task { await search() } }
        .onChange(of: store.launcherRole) {
            highlighted = 0
        }
        .onChange(of: mineOnly) {
            highlighted = 0
        }
        .onChange(of: selectedIssue?.id) {
            #if DEBUG
            store.probeLauncherIssue = selectedIssue?.id
            #endif
            if selectedIssue == nil { opensEachPullRequest = false }
        }
        .fileImporter(isPresented: $isBrowsing, allowedContentTypes: [.folder]) { result in
            guard case let .success(url) = result else { return }

            start(in: url.path)
        }
    }

    private func commandFooter(primary: LauncherAction?, folder: Folder?, pullRequest: InboxPullRequest?, issue: InboxIssue?) -> some View {
        let scopeTitle = mode == .newProject ? "Folders" : scopes.first { $0.mode == mode }?.title ?? "Show in Review"
        let issueTitle = selectedIssue?.title ?? issueReference.map { "\($0.repository) #\($0.number)" } ?? issue?.title
        let pullRequestTitle = pullRequest?.title ?? pastedPullRequest.map { "\($0.repository) #\($0.number)" }
        let title = folder.map { URL(filePath: $0.path).lastPathComponent } ?? issueTitle ?? pullRequestTitle ?? highlightedProject?.title ?? scopeTitle
        return LauncherCommandFooter(
            scopeGlyph: scopeGlyph,
            title: title,
            primaryTitle: primary?.title,
            primaryAction: primary.map { ($0.isEnabled, $0.perform) },
            itemActions: (actionsAnchor, { store.launcherActionsShown = true })
        )
    }

    private func primaryAction(folder: Folder?, pullRequest: InboxPullRequest?, issue: InboxIssue?, openable: Int) -> LauncherAction? {
        if mode == .newProject {
            let title = creatingProject != nil ? "Creating…" : folder.flatMap { project(at: $0.path) } == nil ? "Create Project" : "Open Project"
            return LauncherAction(title: title, symbol: "plus", isEnabled: folder != nil && creatingProject == nil, perform: submit)
        }
        if mode == .newSession {
            let agent = otherAgents.isEmpty ? "" : " \(launch.agent.name)"
            let name = folder.map { " in \(URL(filePath: $0.path).lastPathComponent)" } ?? ""
            return LauncherAction(title: "Start\(agent)\(name)", symbol: "plus", isEnabled: folder != nil, perform: submit)
        }
        if issueReference != nil {
            guard openable > 0 else { return nil }

            return LauncherAction(title: "Open \(openable) Pull Request\(openable == 1 ? "" : "s")", symbol: "arrow.up.forward", perform: submit)
        }
        if mode == .showPullRequestInReview {
            let canShow = (pullRequest != nil || pastedPullRequest != nil) && AppAction.showPullRequestInReview.isAvailable(in: store)
            return LauncherAction(title: "Show in Review", symbol: AppAction.showPullRequestInReview.symbol, isEnabled: canShow, perform: submit)
        }
        if mode == .pullRequests {
            let opening = pullRequest.map { store.opening(of: PullRequestLink(repository: $0.repository, number: $0.number)) }
            let title = switch opening {
            case let .session(session)?: store.tab(forSession: session.id) == nil ? "Resume Session" : "Switch To Session"
            case .some(.tab): "Switch To Session"
            case let .worktree(folder)?: "New Worktree in \(URL(filePath: folder).lastPathComponent)"
            case .some(.noCheckout): "No Local Checkout"
            case nil: "Open"
            }
            return LauncherAction(title: title, symbol: "arrow.up.forward", isEnabled: pullRequest != nil, perform: submit)
        }
        if issue != nil {
            return LauncherAction(title: "Open", symbol: "arrow.up.forward", perform: submit)
        }
        if let item = highlightedProject {
            let title = item.kind == .draft ? "Draft Item" : item.kind == .issue ? "Open" : "Open Pull Request"
            let canOpen = item.kind != .draft && item.repository != nil && item.number != nil && item.url != nil
            return LauncherAction(title: title, symbol: "arrow.up.forward", isEnabled: canOpen, perform: submit)
        }
        return nil
    }

    private func showActionMenu() {
        defer { store.launcherActionsShown = false }
        let menu = LauncherAction.menu(currentActions)
        #if DEBUG
        if Snapshot.output != nil {
            print("launcher actions menu: \(menu.snapshotSummary)")
            return
        }
        #endif
        guard actionsAnchor.window != nil else { return }

        menu.popUp(positioning: nil, at: NSPoint(x: actionsAnchor.bounds.width - menu.size.width, y: actionsAnchor.bounds.height + menu.size.height), in: actionsAnchor)
    }

    private var currentActions: [LauncherAction] {
        let pullRequests = rankedPullRequests.pullRequests
        let folder = highlightedFolder
        let pullRequest = pullRequests.indices.contains(highlighted) ? pullRequests[highlighted] : nil
        let linked = (try? issueResult?.get()) ?? []
        let openable = linked.count { store.opening(of: $0.link).isOpenable }
        let primary = primaryAction(folder: folder, pullRequest: pullRequest, issue: highlightedIssue, openable: openable)
        return itemActions(primary: primary, folder: folder, pullRequest: pullRequest, issue: highlightedIssue)
    }

    private func itemActions(primary: LauncherAction?, folder: Folder?, pullRequest: InboxPullRequest?, issue: InboxIssue?) -> [LauncherAction] {
        if mode == .newSession { return folderActions(folder) }

        if mode == .newProject {
            let copyPath = folder.map { folder in LauncherAction(title: "Copy Path", symbol: "document.on.document") { copy(MachinePath.unwrapped(folder.path)) } }
            return [primary, copyPath, browseAction].compactMap(\.self)
        }
        if let reference = issueReference {
            return [primary].compactMap(\.self) + linkActions(selectedIssue?.url ?? reference.url, openKey: "⌥↩")
        }
        if let issue {
            let pullRequests = issue.openPullRequestCount == 0 ? [] : [LauncherAction(title: "Open Pull Requests", symbol: "arrow.up.forward", perform: openPullRequestsOfIssue)]
            return [primary].compactMap(\.self) + pullRequests + linkActions(issue.url, openKey: "⌥↩")
        }
        if let item = highlightedProject {
            let open = LauncherAction(title: "Open", symbol: "arrow.up.forward", isEnabled: primary?.isEnabled == true, perform: submit)
            let statusActions = store.projects.statusOptions(for: item, allowsEditing: allowsProjectEditing).map { option in
                LauncherAction(title: "Move to \(option.name)", symbol: "arrow.right.circle", isEnabled: option.id != item.statusOptionID) {
                    store.projects.move(item, to: option)
                }
            }
            return [open] + linkActions(item.url, openKey: "⌥↩") + statusActions
        }
        if let pullRequest {
            let link = PullRequestLink(repository: pullRequest.repository, number: pullRequest.number)
            return pullRequestActions(link, url: pullRequest.url, primary: primary)
        }
        if let pastedPullRequest, let url = URL(string: query.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return pullRequestActions(pastedPullRequest, url: url, primary: primary)
        }
        return []
    }

    private var browseAction: LauncherAction {
        LauncherAction(title: "Browse for Folder", symbol: "folder", key: "⌘O") { isBrowsing = true }
    }

    private func folderActions(_ folder: Folder?) -> [LauncherAction] {
        let browse = machine == nil ? [browseAction] : []
        let machines = store.machines.connections.isEmpty ? [] : [nil] + store.machines.connections.map { Optional($0.machine.name) }
        let places = browse + machines.filter { $0 != machine }.map { name in
            LauncherAction(title: "Show Folders on \(name ?? "This Mac")", symbol: "desktopcomputer") { machine = name }
        }
        guard let folder else { return places }

        var actions = [
            LauncherAction(title: "Start Session", symbol: "plus") { start(in: folder.path) },
            LauncherAction(
                title: startsInWorktree ? "Start in Main Checkout" : "Start in Worktree",
                symbol: startsInWorktree ? "folder" : "arrow.triangle.branch",
                key: startsInWorktree ? "⌥↩" : nil,
                isEnabled: startsInWorktree || Store.canStartInWorktree(launch.agent, in: folder.path)
            ) {
                start(in: folder.path, checkout: startsInWorktree ? .main : .worktree)
            },
        ]
        for (index, other) in otherAgents.enumerated() {
            actions.append(LauncherAction(title: "Start with \(other.name)", symbol: "person", key: index == 0 ? "⌥⇧↩" : nil) { start(other, in: folder.path) })
        }
        actions.append(LauncherAction(title: "Copy Path", symbol: "document.on.document") { copy(MachinePath.unwrapped(folder.path)) })
        return actions + places
    }

    private func pullRequestActions(_ link: PullRequestLink, url: URL, primary: LauncherAction?) -> [LauncherAction] {
        var actions = [primary].compactMap(\.self)
        let canShowInReview = AppAction.showPullRequestInReview.isAvailable(in: store)
        if mode == .pullRequests {
            actions.append(LauncherAction(title: "Show in Review", symbol: AppAction.showPullRequestInReview.symbol, key: "⌥↩", isEnabled: canShowInReview) {
                showInReview(link)
            })
        }
        return actions + linkActions(url, openKey: mode == .pullRequests && !canShowInReview ? "⌥↩" : nil)
    }

    private func linkActions(_ url: URL?, openKey: String?) -> [LauncherAction] {
        [
            LauncherAction(title: "Open on GitHub", symbol: "arrow.up.right.square", key: openKey, isEnabled: url != nil) {
                if let url { openOnGitHub(url) }
            },
            LauncherAction(title: "Copy Link", symbol: "link", isEnabled: url != nil) {
                if let url { copy(url.absoluteString) }
            },
        ]
    }

    private func copy(_ string: String) {
        #if DEBUG
        if Snapshot.launcherKeys != nil || Snapshot.output != nil {
            store.probeCopiedStrings.append(string)
            return
        }
        #endif
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    private func folderList(_ matches: [Folder]) -> some View {
        LauncherResultList(contentHeight: $resultsHeight, maxHeight: 380) {
            if let connection, connection.state != .connected {
                LauncherMessage(symbol: "desktopcomputer", title: "\(connection.machine.name) isn’t connected")
            } else if matches.isEmpty {
                LauncherMessage(
                    symbol: "folder",
                    title: query.allSatisfy(\.isWhitespace) ? "No session folders yet" : "No matching folders",
                    detail: query.allSatisfy(\.isWhitespace) ? "Type a path or browse." : nil
                )
            } else {
                LauncherSectionHeader(query.allSatisfy(\.isWhitespace) ? mode == .newProject ? "Suggested Folders" : "Recent Folders" : "Folders")
                ForEach(Array(matches.enumerated()), id: \.element) { index, folder in
                    folderRow(folder, isHighlighted: index == highlighted)
                        .onTapGesture { start(in: folder.path) }
                }
            }
        }
    }

    private func results(pullRequests ranked: (pullRequests: [InboxPullRequest], older: Int), issues rankedIssues: (issues: [InboxIssue], older: Int), issue: IssueReference?, linked: [(pullRequest: LinkedPullRequest, opening: PullRequestOpening)]) -> some View {
        let isBlank = query.allSatisfy(\.isWhitespace)
        let pullRequests = ranked.pullRequests
        let issues = rankedIssues.issues
        let pullRequestGroups = Dictionary(grouping: pullRequests, by: \.role)
        let issueGroups = Dictionary(grouping: issues, by: \.role)
        let entries = mode == .projects ? projectEntries : []
        let startsPullRequestSection = { (index: Int) in index == 0 || pullRequests[index - 1].role != pullRequests[index].role }
        let startsIssueSection = { (index: Int) in index == 0 || (isBlank && issues[index - 1].role != issues[index].role) }

        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    if issue != nil {
                        issueRows(linked)
                    } else if let pastedPullRequest {
                        Button { showInReview(pastedPullRequest) } label: {
                            LauncherRowFrame(symbol: .octicon(.pullRequest), tint: .secondary, title: "\(pastedPullRequest.repository) #\(pastedPullRequest.number)", isHighlighted: true) {
                                EmptyView()
                            }
                        }
                        .buttonStyle(.plain)
                    } else if showsPullRequests {
                        ForEach(Array(pullRequests.enumerated()), id: \.element.id) { index, pullRequest in
                            if startsPullRequestSection(index) {
                                LauncherSectionHeader(pullRequest.role.title, count: pullRequestGroups[pullRequest.role]?.count)
                                    .padding(.top, index == 0 ? 0 : 6)
                                    .id("header\(index)")
                            }
                            let link = PullRequestLink(repository: pullRequest.repository, number: pullRequest.number)
                            pullRequestRow(pullRequest, isHighlighted: index == highlighted)
                                .modifier(ItemPreviewTrigger(reference: ItemReference(url: pullRequest.url), placement: .launcher, store: store))
                                .id(index)
                                .onTapGesture { reveal(.pullRequest(link)) }
                                .contextMenu {
                                    RevealMenu(target: .pullRequest(link)) {
                                        Button("Start Session", systemImage: "play") { open(pullRequest) }
                                    }
                                }
                        }
                        if pullRequests.isEmpty {
                            if store.inbox == nil {
                                LauncherMessage(
                                    symbol: "exclamationmark.circle",
                                    title: store.isInboxLoading ? "Loading pull requests…" : "Couldn’t list pull requests with the GitHub CLI (gh)",
                                    isLoading: store.isInboxLoading
                                )
                            } else {
                                LauncherMessage(symbol: .octicon(.pullRequest), title: isBlank ? "No open pull requests need you" : "No matching pull requests")
                            }
                        }
                    } else if mode == .issues {
                        if !isBlank, !issues.isEmpty {
                            LauncherSectionHeader("Matches", count: issues.count)
                                .id("header0")
                        }
                        ForEach(Array(issues.enumerated()), id: \.element.id) { index, issue in
                            if isBlank, startsIssueSection(index) {
                                LauncherSectionHeader(issue.role.title, count: issueGroups[issue.role]?.count)
                                    .padding(.top, index == 0 ? 0 : 6)
                                    .id("header\(index)")
                            }
                            Button { reveal(.issue(IssueRef(repository: issue.repository, number: issue.number))) } label: {
                                issueRow(issue, isHighlighted: index == highlighted)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                RevealMenu(target: .issue(IssueRef(repository: issue.repository, number: issue.number))) {
                                    Button("Start Session", systemImage: "play") { selectedIssue = issue }
                                }
                            }
                            .modifier(ItemPreviewTrigger(reference: ItemReference(url: issue.url), placement: .launcher, store: store))
                            .id(index)
                        }
                        if issues.isEmpty {
                            if store.issueInbox == nil {
                                LauncherMessage(
                                    symbol: "exclamationmark.circle",
                                    title: store.isIssueInboxLoading ? "Loading issues…" : "Couldn’t list issues with the GitHub CLI (gh)",
                                    isLoading: store.isIssueInboxLoading
                                )
                            } else {
                                LauncherMessage(symbol: .octicon(.issueOpened), title: isBlank ? "No recent open issues" : "No matching issues")
                            }
                        }
                    } else if mode == .projects {
                        projectRows(entries)
                    } else {
                        if !hits.isEmpty {
                            LauncherSectionHeader("Sessions", count: hits.count)
                                .id("header0")
                        }
                        ForEach(Array(hits.enumerated()), id: \.element.id) { index, hit in
                            hitRow(hit, isHighlighted: index == highlighted)
                                .id(index)
                                .onTapGesture { open(hit) }
                        }
                        if hits.isEmpty {
                            let isSearching = !isBlank && (store.searchIndexing != nil || searchedQuery != query)
                            LauncherMessage(
                                symbol: "magnifyingglass",
                                title: isBlank ? "Type to search every session’s prompts and replies" : isSearching ? "Searching…" : "No matching sessions",
                                isLoading: isSearching
                            )
                        }
                    }
                    if ranked.older > 0 || rankedIssues.older > 0 {
                        let note: LocalizedStringKey = ranked.older > 0
                            ? "Type to search ^[\(ranked.older) older pull request](inflect: true)"
                            : "Type to search ^[\(rankedIssues.older) older issue](inflect: true)"
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                }
                .padding(8)
                .id("launcherResultsTop")
                .onGeometryChange(for: Double.self) { $0.size.height } action: { resultsHeight = $0 }
            }
            .frame(height: min(max(resultsHeight, 64), mode.hasItemActions ? 380 : 420))
            .scrollBounceBehavior(.basedOnSize)
            .probeLauncherScrollOffset()
            .onChange(of: highlighted) {
                guard issue == nil, pastedPullRequest == nil else { return }

                let startsSection = switch mode {
                case .pullRequests, .showPullRequestInReview: pullRequests.indices.contains(highlighted) && startsPullRequestSection(highlighted)
                case .issues: issues.indices.contains(highlighted) && startsIssueSection(highlighted)
                case .projects: entries.indices.contains(highlighted) && entries[highlighted].header != nil
                default: highlighted == 0 && !hits.isEmpty
                }
                proxy.scrollToLauncherRow(highlighted, startsSection: startsSection)
            }
        }
    }

    @ViewBuilder
    private func issueRows(_ linked: [(pullRequest: LinkedPullRequest, opening: PullRequestOpening)]) -> some View {
        ForEach(linked, id: \.pullRequest.link) { row in
            Button { openLinkedPullRequests([row.pullRequest]) } label: {
                linkedPullRequestRow(row.pullRequest, opening: row.opening)
            }
            .buttonStyle(.plain)
            .disabled(!row.opening.isOpenable)
        }
        if linked.isEmpty, let selectedIssue, case .success? = issueResult, store.localCheckout(of: selectedIssue.repository) == nil {
            checkoutNotice(repository: selectedIssue.repository, url: selectedIssue.url)
        } else if linked.isEmpty {
            let message = switch issueResult {
            case .none: "Looking up linked pull requests…"
            case let .failure(error): error.message
            case .success: selectedIssue == nil ? "No open linked pull requests" : "Couldn’t start session"
            }
            let symbol: LauncherGlyph = if case .failure? = issueResult { "exclamationmark.circle" } else { .octicon(.pullRequest) }
            LauncherMessage(symbol: symbol, title: message, isLoading: issueResult == nil)
        }
    }

    private func probeCurrentFolder() async {
        guard mode == .newSession else { return }

        let current = store.checkout(of: store.currentCwd)
        guard current != FileManager.default.homeDirectoryForCurrentUser.path,
              !folders.contains(where: { $0.path == current })
        else { return }

        let exists = await Task.detached { assertingOffMain { FileManager.default.fileExists(atPath: current) } }.value
        guard !Task.isCancelled, exists, !folders.contains(where: { $0.path == current }) else { return }

        folders.insert(Folder(path: current, sessions: 0, lastActivity: nil), at: 0)
        matches = rankedFolders()
    }

    private func probeTypedFolders() async {
        guard mode.listsFolders else { return }

        for path in typedPaths where await (try? MachineFiles.kinds(of: [path]))?.first?.isFolder == true {
            guard !Task.isCancelled else { return }

            typedFolderPaths.insert(path)
            matches = rankedFolders()
        }
    }

    private func expandedQuery(on connection: MachineConnection?) -> String {
        let typed = query.trimmingCharacters(in: .whitespaces)
        guard let home = connection?.home, typed.hasPrefix("~") else { return (typed as NSString).expandingTildeInPath }

        return MachinePath.unwrapped(home) + typed.dropFirst()
    }

    private var typedPaths: [String] {
        folderMacs.compactMap { connection in
            let typed = expandedQuery(on: connection)
            guard typed.hasPrefix("/") else { return nil }

            let path = URL(filePath: typed).standardizedFileURL.path
            return connection.map { MachinePath.wrapped(path, on: $0.machine.name) } ?? path
        }
    }

    private func rankedFolders() -> [Folder] {
        let queries = Dictionary(folderMacs.map { ($0?.machine.name, expandedQuery(on: $0)) }) { first, _ in first }
        let scored = folders.enumerated().compactMap { index, folder -> (rank: (Int, Int, Int), folder: Folder)? in
            let path = MachinePath.unwrapped(folder.path)
            guard let query = queries[MachinePath.split(folder.path)?.machine], let score = FuzzyMatch.score(query, name: URL(filePath: path).lastPathComponent, path: path) else { return nil }

            return ((-score, mode == .newProject && project(at: folder.path) != nil ? 1 : 0, index), folder)
        }
        let typed = typedPaths.filter(typedFolderPaths.contains).map { path in folders.first { $0.path == path } ?? Folder(path: path, sessions: 0, lastActivity: nil) }
        let ranked = scored.sorted { $0.rank < $1.rank }.map(\.folder).filter { !typed.contains($0) }
        return Array((typed + ranked).prefix(Self.visibleMatches))
    }

    private func projectFolders(from known: [Folder]) -> [Folder] {
        RemoteProjectFeature.suggestedFolders(from: known.map { store.repositoryRoots[$0.path] ?? $0.path }).map { path in
            let held = known.filter { $0.path == path || $0.path.hasPrefix(path + "/") }
            return Folder(path: path, sessions: held.reduce(0) { $0 + $1.sessions }, lastActivity: held.compactMap(\.lastActivity).max())
        }
    }

    private func project(at path: String) -> ListedProject? {
        store.listedProjects.first { project in
            switch project {
            case let .here(project): project.folder == path
            case let .elsewhere(project, connection): project.folder.map { MachinePath.wrapped($0, on: connection.machine.name) } == path
            }
        }
    }

    private func folderRow(_ folder: Folder, isHighlighted: Bool) -> some View {
        LauncherRowFrame(
            symbol: "folder.fill",
            tint: .secondary,
            title: URL(filePath: MachinePath.unwrapped(folder.path)).lastPathComponent,
            secondary: [MachinePath.abbreviated(folder.path)],
            isHighlighted: isHighlighted,
            monospacedSecondary: true
        ) {
            HStack(spacing: 8) {
                if mode == .newProject, let machine = MachinePath.split(folder.path)?.machine {
                    LauncherRowDetail(machine, symbol: "desktopcomputer")
                }
                if mode == .newProject, project(at: folder.path) != nil {
                    LauncherRowDetail("Project")
                } else if let activity = folder.lastActivity {
                    LauncherRowDetail("\(folder.sessions) \(folder.sessions == 1 ? "session" : "sessions")")
                    LauncherRowDetail(age(since: activity))
                } else {
                    LauncherRowDetail("New folder")
                }
            }
        }
    }

    private func pullRequestRow(_ pullRequest: InboxPullRequest, isHighlighted: Bool) -> some View {
        let sessions = store.sessions(for: PullRequestLink(repository: pullRequest.repository, number: pullRequest.number))
        let state: PullRequestState = pullRequest.isDraft ? .draft : .open
        let tint = !pullRequest.isDraft && pullRequest.reviewDecision == .changesRequested ? theme.closed : state.color(in: theme)
        let author = pullRequest.role == .mine ? nil : pullRequest.author.map { "@\($0)" }
        let secondary = [pullRequest.branch.isEmpty ? nil : pullRequest.branch, author].compactMap(\.self)

        return LauncherRowFrame(symbol: .octicon(Octicon(state)), tint: tint, title: pullRequest.title, secondary: secondary, isHighlighted: isHighlighted) {
            HStack(spacing: 8) {
                LauncherRowDetail("\(pullRequest.repository) #\(pullRequest.number)")
                LauncherRowDetail(age(since: pullRequest.updatedAt))
                switch pullRequest.checks {
                case .passed:
                    LauncherRowDetail("Passed", symbol: "checkmark", tint: theme.working)
                        .accessibilityLabel("Checks passed")

                case .failed:
                    LauncherRowDetail("Failed", symbol: "xmark", tint: theme.closed)
                        .accessibilityLabel("Checks failed")

                case .running:
                    LauncherRowDetail("Running", symbol: "circle.dotted")
                        .accessibilityLabel("Checks running")

                case nil: EmptyView()
                }
                if pullRequest.reviewDecision == .approved {
                    LauncherRowDetail("Approved")
                } else if pullRequest.reviewDecision == .changesRequested {
                    LauncherRowDetail("Changes requested")
                }
                if pullRequest.isDraft {
                    LauncherRowDetail("Draft")
                }
                if !sessions.isEmpty {
                    LauncherRowDetail(String(sessions.count), symbol: "bubble.left")
                        .accessibilityLabel(Text(verbatim: "\(sessions.count) \(sessions.count == 1 ? "session" : "sessions")"))
                }
            }
        }
    }

    private func issueRow(_ issue: InboxIssue, isHighlighted: Bool) -> some View {
        let labels = issue.labels.prefix(2).map(\.name) + (issue.labels.count > 2 ? ["+\(issue.labels.count - 2)"] : [])
        let secondary = [issue.author.map { "@\($0)" }].compactMap(\.self) + labels

        return LauncherRowFrame(symbol: .octicon(.issueOpened), tint: theme.working, title: issue.title, secondary: secondary, isHighlighted: isHighlighted) {
            HStack(spacing: 8) {
                LauncherRowDetail("\(issue.repository) #\(issue.number)")
                LauncherRowDetail(age(since: issue.updatedAt))
                if !issue.reviewPullRequests.isEmpty {
                    LauncherRowDetail("\(issue.reviewPullRequests.count) to review", symbol: .octicon(.pullRequest), tint: theme.needsYou)
                        .accessibilityLabel(Text(verbatim: "\(issue.reviewPullRequests.count) linked pull request\(issue.reviewPullRequests.count == 1 ? "" : "s") waiting for your review"))
                } else if issue.openPullRequestCount > 0 {
                    LauncherRowDetail(String(issue.openPullRequestCount), symbol: .octicon(.pullRequest))
                        .accessibilityLabel(Text(verbatim: "\(issue.openPullRequestCount) linked pull request\(issue.openPullRequestCount == 1 ? "" : "s")"))
                }
            }
        }
    }

    private func checkoutNotice(repository: String, url: URL) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "folder.badge.questionmark")
                .font(.headline)
                .foregroundStyle(theme.needsYou)
                .accessibilityHidden(true)
            Text(verbatim: "No local checkout of \(repository)")
                .fontWeight(.medium)
            Spacer(minLength: 8)
            Button { openOnGitHub(url) } label: {
                LauncherBadge("Open on GitHub", symbol: "arrow.up.right", tint: theme.needsYou)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(theme.needsYou.opacity(0.12), in: .rect(cornerRadius: 12))
        .padding(8)
    }

    private func linkedPullRequestRow(_ pullRequest: LinkedPullRequest, opening: PullRequestOpening) -> some View {
        let link = pullRequest.link
        let state: PullRequestState = pullRequest.isDraft ? .draft : .open
        let failed = opening.isOpenable && issueOpenFailures.contains(link)
        let status = failed ? "Couldn’t open session" : store.issuePullRequestStatus(pullRequest, opening: opening)
        let secondary = [link.repository, "#\(link.number)"] + (pullRequest.isDraft ? ["Draft"] : [])

        return LauncherRowFrame(symbol: .octicon(Octicon(state)), tint: state.color(in: theme), title: pullRequest.title, secondary: secondary) {
            LauncherRowDetail(status, tint: failed ? theme.closed : nil)
        }
        .opacity(opening.isOpenable ? 1 : 0.6)
    }

    private func hitRow(_ hit: SearchHit, isHighlighted: Bool) -> some View {
        let snippets = hit.snippets.map { snippet in
            snippet.highlights.reduce(into: AttributedString(snippet.text)) { text, range in
                guard let range = Range(range, in: text) else { return }

                text[range].foregroundColor = theme.foreground
                text[range].font = .caption.weight(.semibold)
            }
        }

        return LauncherRowFrame(symbol: "text.bubble", tint: .secondary, title: hit.session.title, isHighlighted: isHighlighted, snippets: snippets) {
            HStack(spacing: 8) {
                Text(verbatim: URL(filePath: hit.session.checkout).lastPathComponent)
                Text(verbatim: age(since: hit.session.lastActivity))
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
    }

    private func move(by offset: Int, in count: Int) -> Bool {
        guard count > 0 else { return false }

        highlighted = min(max(highlighted + offset, 0), count - 1)
        return true
    }

    private func submitShortcut(_ modifiers: NSEvent.ModifierFlags, pullRequest: InboxPullRequest?) -> Bool {
        guard modifiers.contains(.option) else { return false }

        if let url = selectedIssue?.url ?? issueReference?.url ?? highlightedIssue?.url ?? highlightedProject?.url {
            openOnGitHub(url)
            return true
        }
        if let pullRequest, showsPullRequests {
            if AppAction.showPullRequestInReview.isAvailable(in: store) {
                showInReview(PullRequestLink(repository: pullRequest.repository, number: pullRequest.number))
            } else if mode == .pullRequests {
                openOnGitHub(pullRequest.url)
            }
            return true
        }
        guard mode == .newSession, let folder = highlightedFolder else { return false }

        if modifiers.contains(.shift) {
            guard let other = otherAgents.first else { return false }

            start(other, in: folder.path)
            return true
        }
        start(in: folder.path, checkout: .main)
        return true
    }

    private func exit() {
        if !mode.hasItemActions {
            store.launcherMode = nil
        } else if selectedIssue != nil {
            selectedIssue = nil
        } else if !query.isEmpty {
            query = ""
        } else {
            store.launcherMode = nil
        }
    }

    private func submit() {
        if issueReference != nil {
            if let linked = try? issueResult?.get() { openIssueResult(linked) }
            return
        }
        if mode == .projects {
            if let item = highlightedProject { open(item) }
            return
        }
        if mode == .issues {
            if let issue = highlightedIssue { reveal(.issue(IssueRef(repository: issue.repository, number: issue.number))) }
            return
        }
        if let pastedPullRequest { return showInReview(pastedPullRequest) }
        if showsPullRequests {
            let pullRequests = rankedPullRequests.pullRequests
            if pullRequests.indices.contains(highlighted) { open(pullRequests[highlighted]) }
            return
        }
        if mode == .search {
            if hits.indices.contains(highlighted) { open(hits[highlighted]) }
            return
        }
        if let folder = highlightedFolder { start(in: folder.path) }
    }

    private func search() async {
        guard mode == .search else { return }

        let query = query
        let index = store.searchIndex
        let version = store.searchIndexVersion
        let sessions = store.activeSessions + store.archivedSessions
        let found = await Task.detached { index.search(query, in: sessions) }.value
        guard query == self.query, version == store.searchIndexVersion else { return }

        hits = found
        searchedQuery = query
        highlighted = min(highlighted, max(found.count - 1, 0))
    }

    private func open(_ hit: SearchHit) {
        store.reveal(.session(hit.id))
        store.launcherMode = nil
    }

    private func cycleScope() -> Bool {
        guard let nextScope else { return false }

        switchScope(to: nextScope)
        return true
    }

    private func switchScope(to scope: LauncherMode) {
        if scope != mode { previousScope = mode }
        store.launcherQuery = query
        store.launcherMode = scope
    }

    private var browseButton: some View {
        Button { isBrowsing = true } label: {
            ViewThatFits(in: .horizontal) {
                Label("Browse…", systemImage: "folder").fixedSize()
                Image(systemName: "folder").accessibilityLabel("Browse…")
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(theme.foreground.opacity(0.09), in: .capsule)
            .contentShape(.capsule)
        }
        .layoutPriority(1)
        .buttonStyle(.plain)
        .keyboardShortcut("o")
        .help("Choose a folder (⌘O)")
    }

    private var machineMenu: some View {
        Menu {
            Picker("Mac", selection: $machine) {
                Text("This Mac").tag(String?.none)
                ForEach(store.machines.connections) { Text($0.machine.name).tag(Optional($0.machine.name)) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "desktopcomputer")
                    .accessibilityHidden(true)
                Text(machine ?? "This Mac")
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(theme.foreground.opacity(0.09), in: .capsule)
            .contentShape(.capsule)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .focusable(false)
        .help("Mac for the new session")
        .accessibilityLabel("Mac")
        .accessibilityValue(machine ?? "This Mac")
        .onAppear { machine = MachinePath.split(store.currentCwd)?.machine }
        .onChange(of: machine) {
            highlighted = 0
            store.launcherLaunch = LaunchChoice(agent: store.defaultAgent(on: connection), on: connection)
            connection?.send(RemoteClientMessage.launchOptions)
            matches = rankedFolders()
        }
        .task(id: machine) { await probeTypedFolders() }
    }

    private var mineChip: some View {
        Button { mineOnly.toggle() } label: {
            Label("Mine", systemImage: mineOnly ? "checkmark" : "person")
                .font(.caption.weight(.medium))
                .imageScale(.small)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(theme.foreground.opacity(mineOnly ? 0.22 : 0.09), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityValue(mineOnly ? "On" : "Off")
        .help("Show only items assigned to you")
    }

    @ViewBuilder private var newProjectNotice: some View {
        if creatingProject != nil || newProjectFailure != nil {
            Divider()
            HStack(spacing: 8) {
                if creatingProject != nil {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
                }
                Text(newProjectFailure ?? "Creating the project on \(creatingProject.flatMap(MachinePath.split)?.machine ?? "this Mac")…")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var projectNotices: some View {
        if let failure = store.projects.moveFailure {
            Divider()
            ProjectMoveNotice(failure: failure)
        }
        if let item = missingProjectItem, item.id == highlightedProject?.id, let repository = item.repository, let url = item.url {
            Divider()
            checkoutNotice(repository: repository, url: url)
        }
    }

    @ViewBuilder
    private func projectRows(_ entries: [ProjectEntry]) -> some View {
        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
            if let header = entry.header {
                LauncherSectionHeader(header, count: entry.count)
                    .padding(.top, index == 0 ? 0 : 6)
                    .id("header\(index)")
            }
            Button { open(entry.item) } label: {
                ProjectItemRow(
                    item: entry.item,
                    project: entry.project,
                    sessions: entry.item.kind == .pullRequest ? entry.item.repository.flatMap { repository in entry.item.number.map { store.sessions(for: PullRequestLink(repository: repository, number: $0)).count } } ?? 0 : 0,
                    isHighlighted: index == highlighted
                )
            }
            .buttonStyle(.plain)
            .disabled(entry.item.kind == .draft)
            .contextMenu { projectMenu(entry.item) }
            .id(index)
        }
        if entries.isEmpty {
            ProjectNotice(state: store.projects.state, hasProjects: !store.projects.selectedBoards.isEmpty, isFiltered: mineOnly || !query.allSatisfy(\.isWhitespace))
        }
    }

    @ViewBuilder
    private func projectMenu(_ item: ProjectItem) -> some View {
        if let url = item.url {
            Button("Open on GitHub") { openOnGitHub(url) }
        }
        ProjectMoveToStatusMenu(item: item)
    }

    private func open(_ item: ProjectItem) {
        guard let repository = item.repository, let number = item.number, let url = item.url else { return }
        guard item.kind == .pullRequest else {
            selectedIssue = InboxIssue(repository: repository, number: number, url: url, title: item.title, updatedAt: item.updatedAt ?? .now, openPullRequestCount: 0)
            return
        }

        let link = PullRequestLink(repository: repository, number: number)
        let opening = store.opening(of: link)
        if case .noCheckout = opening { return missingProjectItem = item }

        store.openPullRequest(link, url: url, opening: opening, launch: launch)
        store.launcherMode = nil
    }

    private func open(_ pullRequest: InboxPullRequest) {
        let link = PullRequestLink(repository: pullRequest.repository, number: pullRequest.number)
        if mode == .showPullRequestInReview { return showInReview(link) }

        let opening = store.opening(of: link)
        if case .noCheckout = opening { return missingCheckout = pullRequest }

        store.openPullRequest(link, url: pullRequest.url, opening: opening, launch: launch)
        store.launcherMode = nil
    }

    private func showInReview(_ link: PullRequestLink) {
        guard AppAction.showPullRequestInReview.isAvailable(in: store), let tab = store.selectedTabID else { return }

        store.launcherMode = nil
        Task {
            if case let .failure(error) = await store.showPullRequestInReview(number: link.number, repository: link.repository, in: tab) {
                store.showPullRequestFailure = error.message
            }
        }
    }

    private func openLinkedPullRequests(_ pullRequests: [LinkedPullRequest]) {
        guard !pullRequests.isEmpty else { return }

        var selectsTab = true
        for pullRequest in pullRequests {
            let opening = store.opening(of: pullRequest.link)
            guard opening.isOpenable else { continue }

            if store.openPullRequest(pullRequest.link, url: pullRequest.url, opening: opening, launch: launch, selectsTab: selectsTab) {
                selectsTab = false
                issueOpenFailures.remove(pullRequest.link)
            } else {
                issueOpenFailures.insert(pullRequest.link)
            }
        }
        guard !selectsTab, issueOpenFailures.isEmpty, let linked = try? issueResult?.get(),
              linked.allSatisfy({ store.opening(of: $0.link).isOpenable })
        else { return }

        store.launcherMode = nil
    }

    private func lookup(_ issue: IssueReference) async -> Result<[LinkedPullRequest], IssuePullRequests.LookupError>? {
        #if DEBUG
        if Snapshot.output != nil { return Snapshot.linkedPullRequests(for: issue) }
        #endif
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return nil }

        return await Task.detached { PullRequestStatus.linkedPullRequests(issue: issue) }.value
    }

    private func openPullRequestsOfIssue() {
        opensEachPullRequest = true
        if issueReference == nil { selectedIssue = highlightedIssue } else { submit() }
    }

    private func openIssueResult(_ linked: [LinkedPullRequest]) {
        if linked.isEmpty, let selectedIssue {
            store.startIssueSession(repository: selectedIssue.repository, number: selectedIssue.number, url: selectedIssue.url, title: selectedIssue.title, launch: launch)
        } else if opensEachPullRequest {
            opensEachPullRequest = false
            openLinkedPullRequests(linked)
        } else if let issueReference {
            store.openIssueSession(IssueRef(repository: issueReference.repository, number: issueReference.number), url: issueReference.url, role: selectedIssue?.role, linked: linked, launch: launch)
        }
    }

    private func reveal(_ target: RevealTarget) {
        store.launcherMode = nil
        store.reveal(target)
    }

    private func openOnGitHub(_ url: URL) {
        store.launcherMode = nil
        #if DEBUG
        if Snapshot.launcherKeys != nil { return store.probeOpenedURLs.append(url) }
        #endif
        store.openExternalLink(url)
    }

    private func openProject(in path: String) {
        guard creatingProject == nil else { return }

        if let project = project(at: path) {
            store.launcherMode = nil
            store.open(project)
            return
        }

        creatingProject = path
        newProjectFailure = nil
        Task {
            let created = await createProject(in: path)
            creatingProject = nil
            switch created {
            case let .success(id):
                guard store.launcherMode == .newProject else { return }

                store.launcherMode = nil
                if let project = store.listedProjects.first(where: { $0.id == id }) { store.open(project) }

            case let .failure(failure): newProjectFailure = failure.message
            }
        }
    }

    private func createProject(in path: String) async -> Result<UUID?, ProjectFailure> {
        guard let connection = store.machines.connection(for: path) else { return await store.createProject(in: path, agent: launch.agent).map(Optional.some) }

        let folder = MachinePath.unwrapped(path)
        let existing = Set(connection.projects.map(\.id))
        let agent = launch.agent.rawValue
        if let error = await connection.askAboutProject({ .createProject(request: $0, folder: folder, agent: agent) }) { return .failure(ProjectFailure(message: error)) }

        return .success((connection.projects.first { !existing.contains($0.id) } ?? connection.projects.first { $0.folder == folder })?.id)
    }

    private func start(_ agent: Agent, in path: String) {
        store.openSession(agent, cwd: path)
        store.launcherMode = nil
    }

    private func start(in path: String, checkout: NewSessionCheckout = .preferred) {
        if mode == .newProject { return openProject(in: path) }

        store.openSession(launch.agent, cwd: path, checkout: checkout, options: launch.options)
        store.launcherMode = nil
    }
}
