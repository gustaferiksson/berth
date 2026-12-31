#if DEBUG
import AppKit
import BerthCore
import GhosttyTerminal

extension Snapshot {
    @MainActor static var shownChangeOrder: [String] = []

    static func probeStackedPullRequest(store: Store, own: String, save: (String) -> Void) async {
        guard let task = store.task(containing: own) else { return print("stacked rows: FAIL, no task") }

        try? await Task.sleep(for: .seconds(3))
        store.reviewScopes[own] = "changes"
        store.reviewRepoTabs[task.id] = ReviewRepoSelection.id(root: RepositoryRoot.resolve(tasksReviewFolder + "/auth"), pullRequest: stackedPullRequestNumbers[0])
        try? await Task.sleep(for: .seconds(4))
        save(".stacked.png")
        let order = await MainActor.run { shownChangeOrder }
        let isDiffRight = Set(order) == Set(stackedPullRequestFixture.files.map(\.path)) && order.count == stackedPullRequestFixture.files.count
        print("stacked rows: shown files \(order), \(isDiffRight ? "PASS" : "FAIL, not the PR's changes")")
    }

    static func focusReviewList(in window: NSWindow) {
        let tables = descendantViews(window.contentView ?? NSView()).compactMap { $0 as? NSTableView }
        guard let table = tables.max(by: { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }) else { return }

        window.makeFirstResponder(table)
    }

    static func probeRevealPullRequest(store: Store, own: String, window: NSWindow, save: (String) -> Void) async {
        guard let pullRequest = store.reviewModels[own]?.changes.flatMap({ store.pullRequests(inRoot: nil, of: own, branch: $0.branch).first }), let link = pullRequest.link else { return print("reveal pull request: FAIL, no branch pull request") }

        if let pane = UserDefaults.standard.string(forKey: "snapshotTasksReviewReveal").flatMap(SessionPane.init(rawValue:)), let session = store.selectedTabID {
            store.sessionPanes[session] = pane
        } else {
            store.showsReviewPanel = false
        }
        try? await Task.sleep(for: .seconds(1))
        save(".reveal-start.png")
        store.reveal(.pullRequest(link))
        for (index, delay) in [0.05, 0.3, 1.5].enumerated() {
            try? await Task.sleep(for: .seconds(delay))
            let controls = descendantViews(window.contentView ?? NSView()).compactMap { $0 as? NSSegmentedControl }
            let sizes = controls.map { "\($0.accessibilityLabel() ?? "-") frame \(Int($0.frame.width))x\(Int($0.frame.height)) fitting \(Int($0.fittingSize.width))x\(Int($0.fittingSize.height))" }
            let fits = !controls.isEmpty && controls.allSatisfy { abs($0.frame.height - $0.fittingSize.height) < 0.5 }
            print("reveal pull request \(index): scope \(store.reviewScopes[own] ?? "-"), controls \(sizes) \(fits ? "PASS" : "FAIL")")
            save(".reveal-\(index).png")
        }
    }

    private static func descendantViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendantViews) }

    static func seedReviewSinceAndMarks(store: Store, model: ReviewModel) async {
        if let ref = UserDefaults.standard.string(forKey: "snapshotReviewSince") {
            let found = await model.setSince(ref)
            print("review since \(ref) found \(found), \(model.changes?.since.map { "\($0.shortSHA) committed \(model.changes?.committed.map(\.path) ?? [])" } ?? "-")")
        }
        if UserDefaults.standard.bool(forKey: "snapshotReviewSinceLastReview") {
            let failure = await model.sinceLastReview(repository: "acme/billing", number: 1)
            print("review since last review \(failure ?? "ok"), \(model.changes?.since.map { "\($0.shortSHA) committed \(model.changes?.committed.map(\.path) ?? [])" } ?? "-")")
        }
        if let specs = UserDefaults.standard.string(forKey: "snapshotReviewMarks"), let tab = store.selectedTabID {
            let marks = specs.split(separator: ";").compactMap { entry -> ControlReviewMark? in
                let parts = entry.split(separator: "|", maxSplits: 1)
                guard let range = parts.first?.wholeMatch(of: /(.+):([0-9]+)(?:-([0-9]+))?/), let start = Int(range.2) else { return nil }

                return ControlReviewMark(path: String(range.1), startLine: start, endLine: range.3.flatMap { Int($0) } ?? start, note: parts.dropFirst().first.map(String.init) ?? "")
            }
            let response = await store.updateReviewMarks(marks, base: UserDefaults.standard.string(forKey: "snapshotReviewMarkBase"), in: tab)
            print("review marks \(response.succeeded ? response.text ?? "-" : response.error ?? "failed"), tabs \(model.tabs.map(\.document.path))")
        }
    }

    private static let tasksReviewScript = """
    set -e
    rm -rf "$1"
    mkdir -p "$1"
    export GIT_CEILING_DIRECTORIES="$1"
    repository() {
      mkdir -p "$1/$2" && cd "$1/$2" && git init -q -b main
    }
    repository "$1" billing
    printf '# Billing\\n' > README.md
    mkdir src docs
    printf 'func export() {}\\n' > src/export.swift
    git add . && git commit -q -m init
    git checkout -q -b usage-export
    printf 'func export() {}\\nfunc exportRows() {}\\n' > src/export.swift
    printf 'func csv() {}\\n' > src/csv.swift
    git add . && git commit -q -m "Add the usage export"
    printf '# Billing\\nUsage export\\n' > README.md
    printf 'columns\\n' > docs/columns.md
    repository "$1" web
    mkdir src
    printf 'export const App = 1\\n' > src/App.tsx
    git add . && git commit -q -m init
    git checkout -q -b feat/export-button
    printf 'export const Button = 1\\n' > src/ExportButton.tsx
    git add . && git commit -q -m "Add the export button"
    printf 'export const App = 2\\n' > src/App.tsx
    repository "$1" infra
    printf 'name: ci\\n' > ci.yml
    git add . && git commit -q -m init
    git checkout -q -b ci-cache
    printf 'name: ci\\ncache: true\\n' > ci.yml
    printf 'cache: v1\\n' > cache.yml
    for name in ledger mobile docs $2; do
      repository "$1" "$name"
      printf '# %s\\n' "$name" > README.md
      git add . && git commit -q -m init
      git remote add origin "https://github.com/acme/$name.git"
    done
    for name in $2; do
      git -C "$1/$name" checkout -q -b chore/node-26
      git -C "$1/$name" update-ref refs/remotes/origin/main main
    done
    if [ -n "$4" ]; then
      count=0
      for name in $2; do
        count=$((count + 1))
        for file in $(seq 1 $((count % 4))); do printf 'change\\n' > "$1/$name/change-$file.txt"; done
      done
    fi
    if [ -n "$3" ]; then
      repository "$1" scratch
      printf 'notes\\n' > notes.txt
      git add . && git commit -q -m init
      printf 'draft\\n' > draft.txt
    fi
    git -C "$1/ledger" worktree add -q -b usage-adjustments "$1/ledger-pr"
    printf 'adjustments\n' > "$1/ledger-pr/adjustments.md"
    git -C "$1/infra" worktree add -q -b ci-lint "$1/infra-pr"
    """

    static let tasksReviewFolder: String = {
        try? FileManager.default.createDirectory(atPath: tasksReviewParent, withIntermediateDirectories: true)
        let folder = FileManager.default.currentDirectoryPath + "/.build/tasks-review"
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", tasksReviewScript, "sh", folder, tasksReviewExtraRepositories.joined(separator: " "), reviewSections == "single" ? "scratch" : "", tasksReviewManyRepositories ? "many" : ""]
        try? process.run()
        process.waitUntilExit()
        return folder
    }()

    static let tasksReviewParent = NSTemporaryDirectory() + "berth-tasks-review-parent"

    static let tasksReviewSession = UserDefaults.standard.string(forKey: "snapshotTasksReviewSession") ?? "task-usage-api"

    static var tasksReviewLinkedRepos: Bool { UserDefaults.standard.bool(forKey: "snapshotTasksReviewLinkedRepos") }

    static let tasksReviewLinkedPullRequests: [PullRequestLink: PullRequest] = {
        guard UserDefaults.standard.bool(forKey: "snapshotTasksReview"), tasksReviewLinkedRepos else { return [:] }

        var rows: [(repository: String, number: Int, title: String, state: PullRequestState, head: String?)] = [
            ("acme/ledger", 71, "Track usage in the ledger", .merged, nil),
            ("acme/ledger", 72, "Include adjustments in usage totals", .open, "usage-adjustments"),
            ("acme/mobile", 81, "Show invoice usage on mobile", .merged, nil),
            ("acme/mobile", 82, "Add the mobile export action", .open, "mobile-export"),
            ("acme/docs", 91, "Document invoice usage", .merged, nil),
            ("acme/docs", 92, "Explain the CSV export format", .open, "csv-format"),
        ]
        if reviewSections == "three" {
            rows += [
                ("acme/billing", 51, "Count usage per invoice line", .merged, nil),
                ("acme/billing", 52, "Add the usage export schema", .merged, nil),
                ("acme/billing", 53, "Store usage snapshots nightly", .merged, nil),
                ("acme/billing", 54, "Backfill usage for old invoices", .merged, nil),
                ("acme/billing", 55, "Stream the usage export", .closed, nil),
            ]
        }
        if reviewSections == "single" {
            rows += tasksReviewExtraRepositories.enumerated().map { index, name in ("acme/\(name)", 31 + index * 10, "Move \(name) to Node 26", index.isMultiple(of: 2) ? .open : .draft, "chore/node-26") }
        }
        if reviewSections == "single", tasksReviewManyRepositories {
            rows += tasksReviewExtraRepositories.enumerated().filter { $0.offset % 3 == 1 }.map { index, name in ("acme/\(name)", 32 + index * 10, "Move \(name) to Node 25", .merged, nil) }
        }
        var pullRequests = Dictionary(uniqueKeysWithValues: rows.map { row in
            let link = PullRequestLink(repository: row.repository, number: row.number)
            let url = URL(string: "https://github.com/\(row.repository)/pull/\(row.number)")!
            let isExport = row.repository == "acme/billing" && (51...55).contains(row.number)
            let closing = isExport ? [ClosingIssue(ref: IssueRef(repository: "acme/billing", number: 57), title: "Usage export for invoices", state: .open)] : sectionClosing(repository: row.repository, number: row.number, usage: [ClosingIssue(ref: IssueRef(repository: "acme/core", number: 642), title: "Update the runtime to Node 26 from 22", state: .open)])
            let closedAt = [.merged, .closed].contains(row.state) ? Date.now.addingTimeInterval(-Double(row.number) * 3600) : nil
            return (link, PullRequest(number: row.number, url: url, title: row.title, state: row.state, baseRefName: row.head == "chore/node-26" ? "chore/pre-node-26" : nil, headRefName: row.head, closingIssues: closing, closedAt: closedAt, additions: row.number * 37 % 300 + 6, deletions: row.number * 11 % 40))
        })
        for (index, name) in tasksReviewExtraRepositories.prefix(2).enumerated() {
            let number = stackedPullRequestNumbers[index]
            let url = URL(string: "https://github.com/acme/\(name)/pull/\(number)")!
            let closing = [ClosingIssue(ref: IssueRef(repository: "acme/core", number: 644), title: "Prepare the code for Node 26", state: .open)]
            pullRequests[PullRequestLink(repository: "acme/\(name)", number: number)] = PullRequest(number: number, url: url, title: "Prepare \(name) for Node 26", state: .open, baseRefName: "main", headRefName: "chore/pre-node-26", closingIssues: closing)
        }
        return pullRequests
    }()

    static let stackedPullRequestNumbers = [20, 30]

    static let stackedPullRequestFixture = ReviewPullRequestFiles(
        compare: .range(base: String(repeating: "2", count: 40), head: String(repeating: "3", count: 40)),
        files: [ReviewFile(path: "package.json", oldPath: nil, status: .modified, additions: 2, deletions: 1), ReviewFile(path: "src/runtime.ts", oldPath: nil, status: .added, additions: 14, deletions: nil)]
    )

    static let exportPullRequestFixture = ReviewPullRequestFiles(
        compare: .range(base: String(repeating: "4", count: 40), head: String(repeating: "5", count: 40)),
        files: [ReviewFile(path: "Sources/Usage/InvoiceLine.swift", oldPath: nil, status: .added, additions: 81, deletions: nil), ReviewFile(path: "Sources/Usage/UsageCounter.swift", oldPath: nil, status: .modified, additions: 12, deletions: 1)]
    )

    static let tasksReviewManyRepositories = UserDefaults.standard.bool(forKey: "snapshotReviewManyRepos")

    static let tasksReviewExtraRepositories: [String] = {
        guard reviewSections == "single" else { return [] }
        guard tasksReviewManyRepositories else { return ["auth", "gateway", "portal", "reports", "search"] }

        let stems = ["phase-one-xyz-pre-processing", "customer-onboarding-workflow", "gateway", "invoice-reconciliation-service", "web", "notification-dispatcher-worker", "ledger-export-pipeline", "auth", "mobile-release-automation", "usage-metering-collector"]
        return (0..<20).map { index in index < 10 ? "acme-\(stems[index])" : "\(stems[index - 10])-\(index)" }
    }()

    static func sectionClosing(repository: String, number: Int, usage: [ClosingIssue]) -> [ClosingIssue] {
        if reviewSections == "single" { return usage }
        guard reviewSections == "three", repository == "acme/ledger" || repository == "acme/billing" && number == 62 else { return [] }

        return [ClosingIssue(ref: IssueRef(repository: "acme/ledger", number: 58), title: "Reconcile ledger entries against settlements", state: .open)]
    }

    static func prepareTasksReview(store: Store) {
        let session = tasksReviewSession
        let folder = store.sessionsByID[session]?.cwd ?? tasksReviewFolder + "/billing"
        store.openShell(cwd: folder, command: UserDefaults.standard.string(forKey: "snapshotRemoteLog").map { "/usr/bin/tee -a '\($0)'" })
        store.tabs.replaceAll(store.tabs.map { $0.id == store.selectedTabID ? Tab(id: $0.id, kind: .claude, cwd: folder, sessionID: session, terminal: $0.terminal) : $0 })
        let names = ["task-usage-api": reviewSections == "single" ? ["infra", "scratch"] : ["infra"], "task-parent": ["billing", "web"]][session] ?? ["billing"]
        let edited = names.map { RepositoryRoot.resolve(tasksReviewFolder + "/" + $0) }
        if !UserDefaults.standard.bool(forKey: "snapshotTasksReviewTranscript") { store.editedRepositories[session] = Dictionary(uniqueKeysWithValues: edited.map { ($0, $0) }) }
        if UserDefaults.standard.string(forKey: "snapshotRemoteLog") != nil, let live = try? JSONDecoder().decode(LiveSession.self, from: Data(#"{"pid":1,"sessionId":"\#(session)","cwd":"\#(folder)","status":"idle","startedAt":0}"#.utf8)) {
            store.fakeLiveSessions = [live]
            store.refreshLive()
        }
        if AppAction.showChanges.isAvailable(in: store) { AppAction.showChanges.perform(on: store) }
        store.prepareReviewModel()
        store.refreshEditedRepositories()
    }

    static func captureTasksReview(store: Store, window: NSWindow, output: URL) async {
        let own = tasksReviewSession
        let linkedRepos = tasksReviewLinkedRepos
        if linkedRepos { await store.waitForLocalClones() }
        let save = { (suffix: String) in
            guard let image = image(of: window) else { return }

            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output.path + suffix))
        }
        let deadline = Date.now + 30
        while Date.now < deadline, store.sessionReviewModels.count < 3 || store.sessionReviewModels.contains(where: { $0.changes == nil && $0.error == nil }) { try? await Task.sleep(for: .milliseconds(100)) }
        if let scope = UserDefaults.standard.string(forKey: "snapshotReviewScope") { store.reviewScopes[own] = scope }
        if let name = UserDefaults.standard.string(forKey: "snapshotReviewRepoTab"), let task = store.task(containing: own) {
            let parts = name.split(separator: "#").map(String.init)
            let root = RepositoryRoot.resolve(tasksReviewFolder + "/" + parts[0])
            store.reviewRepoTabs[task.id] = if name == "overview" { nil } else if parts.count == 2, let number = Int(parts[1]) { ReviewRepoSelection.id(root: root, pullRequest: number) } else { root }
        }
        try? await Task.sleep(for: .seconds(2))
        print("transcript of \(own): \(store.index.url(ofSession: own)?.lastPathComponent ?? "not indexed") (claude directory \(Store.claudeDirectory.path)), edited repositories \(store.editedRepositories[own]?.keys.map { URL(filePath: $0).lastPathComponent } ?? [])")
        if own != "task-usage-api" {
            let title = store.task(containing: own).map(store.title(of:)) ?? "none"
            let repositories = store.reviewRepositories[own] ?? []
            print("session \(own): task \(title), repositories \(repositories.map { "\($0.name)\($0.isEdited ? " (edited)" : "")" })")
            save(".stack.png")
            return
        }
        if linkedRepos, let session = store.sessionsByID[own] {
            let ownName = URL(filePath: store.repositoryRoot(ofSession: own) ?? session.cwd).lastPathComponent
            let names = [ownName] + (store.reviewRepositories[own]?.map { "\($0.name) in \(URL(filePath: $0.folder).lastPathComponent)" } ?? [])
            print("review repos: \(names.joined(separator: ", "))")
            print("badge PRs: \(store.pullRequests(of: session).count)")
        }
        let key = { (name: String) in Store.reviewKey(own, root: RepositoryRoot.resolve(tasksReviewFolder + "/" + name)) }
        let models = [("billing", store.reviewModels[own]), ("web", store.reviewModels[key("web")]), ("infra", store.reviewModels[key("infra")])]
        if let task = store.task(containing: own) {
            let members = task.sessionIDs.compactMap { store.sessionsByID[$0] }
            print("task card: \(store.title(of: task)) | issue \(task.issue.map { "\($0.repository)#\($0.number)" } ?? "none") | members \(members.map(\.id)) | PRs \(store.pullRequestCount(of: members, in: task))")
        } else {
            print("task card: none")
        }
        let describeRepositories = { (label: String) in
            print("repository sections \(label):")
            for (name, model) in models {
                guard let model, let changes = model.changes else { print("  \(name): no model or changes"); continue }

                let pullRequests = store.pullRequests(inRoot: name == "billing" ? nil : RepositoryRoot.resolve(tasksReviewFolder + "/" + name), of: own, branch: changes.branch)
                let collapsed = !(store.reviewRepositoryExpansion[RepositoryRoot.resolve(tasksReviewFolder + "/" + name)] ?? (name == "billing"))
                print("  \(name)\(collapsed ? " (collapsed)" : ""): \(changes.branch) → \(changes.base ?? "-") | PRs \(pullRequests.map { "#\($0.number) \($0.state.rawValue) checks \($0.checks?.rawValue ?? "-")" }) | uncommitted \(changes.uncommitted.map(\.path)) | committed \(changes.committed.map(\.path)) | base \(model.pullRequestBase.map { "\($0.base)" } ?? "-")")
            }
            print("  extras shown: \(store.reviewRepositories[own]?.map { "\($0.name)\($0.isEdited ? " (edited)" : "")" } ?? []), active root \(store.activeReviewRoots[own] ?? "own"), review roots \(store.sessionReviewModels.compactMap { $0.changes?.root.split(separator: "/").last.map(String.init) })")
        }
        describeRepositories("at start")
        save(".stack.png")
        if UserDefaults.standard.string(forKey: "snapshotTasksReviewReveal") != nil {
            await probeRevealPullRequest(store: store, own: own, window: window, save: save)
            return
        }
        if reviewSections == "single", UserDefaults.standard.bool(forKey: "snapshotReviewStackedRows") {
            await probeStackedPullRequest(store: store, own: own, save: save)
            return
        }
        let repositoryRows = { (label: String) in
            let rows = (store.reviewRepositories[own] ?? []).map { "\($0.name) in \(URL(filePath: $0.folder).lastPathComponent) \(store.reviewModels[Store.reviewKey(own, root: $0.root)]?.changes?.branch ?? "-")" }
            print("repo rows \(label): \(rows)")
        }
        repositoryRows("at start")
        if let refreshes = UserDefaults.standard.string(forKey: "snapshotTasksReviewRefreshes").flatMap(Int.init) {
            let signature = {
                (store.reviewRepositories[own] ?? []).map { repository in
                    "\(repository.name) in \(URL(filePath: repository.folder).lastPathComponent) \(store.reviewModels[Store.reviewKey(own, root: repository.root)].map { "\(ObjectIdentifier($0).hashValue)" } ?? "-")"
                }
            }
            var seen = [signature()]
            for _ in 0..<refreshes {
                let refresh = Task { await store.refreshReview() }
                let end = Date.now + 2
                while Date.now < end {
                    if signature() != seen.last { seen.append(signature()) }
                    try? await Task.sleep(for: .milliseconds(5))
                }
                await refresh.value
            }
            print("review refreshes: \(refreshes), row or model changes \(seen.count - 1) \(seen.count == 1 ? "PASS" : "FAIL")")
        }
        if UserDefaults.standard.bool(forKey: "snapshotTasksReviewLatePullRequests") {
            try? await Task.sleep(for: .seconds(1))
            store.injectLinkedPullRequests(tasksReviewLinkedPullRequests)
            try? await Task.sleep(for: .seconds(2))
            repositoryRows("after the linked pull requests arrived")
            save(".late.png")
        }
        for (number, step) in (UserDefaults.standard.string(forKey: "snapshotTasksReviewRepoActions") ?? "").split(separator: "|").enumerated() {
            let parts = step.split(separator: ":").map(String.init)
            let root = { (name: String) in store.reviewRepositories[own]?.first { URL(filePath: $0.folder).lastPathComponent == name }?.root ?? RepositoryRoot.resolve(tasksReviewFolder + "/" + name) }
            try? await Task.sleep(for: .seconds(1))
            switch parts[0] {
            case "menu":
                let target = root(parts[1])
                print("menu \(parts[1]): Remove from Review, Show Worktree \(store.reviewWorktreeChoices(replacing: target, in: own).map { "\($0.path.split(separator: "/").last ?? "") (\($0.branch ?? "-"))" }), Check Out \(store.reviewCheckoutChoices(replacing: target, in: own).map { "#\($0.number)" }), Add Folder \(store.reviewFolderSuggestions(for: own).map { "\($0.path.split(separator: "/").last ?? "")" })")

            case "remove": store.removeReviewFolder(root(parts[1]), from: own)

            case "swap": await print("swap \(parts[1]) -> \(parts[2]): \(store.showReviewWorktree(tasksReviewFolder + "/" + parts[2], replacing: root(parts[1]), in: own) ?? "ok")")

            case "add": await print("add \(parts[1]): \(store.addReviewFolder(tasksReviewFolder + "/" + parts[1], to: own) ?? "ok")")

            case "unlink":
                if let link = PullRequestLink.parse("https://github.com/" + parts[1]), let model = store.reviewModels[own] { store.unlinkPullRequest(link, inReviewOf: model) }

            case "undo": store.windowUndoManager?.undo()

            default: break
            }
            try? await Task.sleep(for: .seconds(2))
            repositoryRows(step.description)
            print("session pull requests \(store.sessionsByID[own].map(store.pullRequests(of:))?.map { "\($0.repository)#\($0.number)" } ?? [])")
            save(".repo-\(number + 1).png")
        }
        if UserDefaults.standard.bool(forKey: "snapshotTasksReviewTransition"), let task = store.task(containing: own) {
            let infra = RepositoryRoot.resolve(tasksReviewFolder + "/infra")
            store.reviewRepoTabs[task.id] = infra
            try? await Task.sleep(for: .seconds(2))
            save(".infra-tab.png")
            store.editedRepositories[own] = [:]
            store.refreshEditedRepositories()
            try? await Task.sleep(for: .seconds(3))
            print("transition: repositories \(store.reviewRepositories[own]?.map(\.name) ?? []), picked \(store.reviewRepoTabs[task.id].map { URL(filePath: $0).lastPathComponent } ?? "-")")
            save(".infra-gone.png")
            if let tab = store.tabs.first(where: { $0.id == store.selectedTabID }), let index = store.tabs.firstIndex(where: { $0.id == tab.id }) {
                store.tabs[index].cwd = tasksReviewFolder + "/web"
                store.prepareReviewModel()
                try? await Task.sleep(for: .seconds(3))
                print("transition: relocated model folder \(store.reviewModels[own]?.folder ?? "-")")
                save(".relocated.png")
            }
        }
        if let names = UserDefaults.standard.string(forKey: "snapshotTasksReviewCollapse") {
            for name in names.split(separator: "|") { store.reviewRepositoryExpansion[RepositoryRoot.resolve(tasksReviewFolder + "/" + name)] = false }
            try? await Task.sleep(for: .seconds(2))
            save(".collapsed.png")
        }
        for step in (UserDefaults.standard.string(forKey: "snapshotTasksReviewDefaults") ?? "").split(separator: "|") {
            let pair = step.split(separator: "=")
            guard pair.count == 2 else { continue }

            var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            arguments[String(pair[0])] = String(pair[1])
            UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
            try? await Task.sleep(for: .seconds(2))
            save(".\(pair[0])-\(pair[1]).png")
        }
        let points = Dictionary(uniqueKeysWithValues: (UserDefaults.standard.string(forKey: "snapshotTasksReviewPoints") ?? "").split(separator: "|").compactMap { entry -> (String, [Double])? in
            let parts = entry.split(separator: "=")
            return parts.count == 2 ? (String(parts[0]), parts[1].split(separator: ",").compactMap { Double($0) }) : nil
        })
        let click = { (name: String, count: Int) async in
            guard let point = points[name], point.count == 2 else { return }

            let location = NSPoint(x: point[0], y: (window.contentView?.frame.height ?? 0) - point[1])
            for number in 1...count {
                let event = { (type: NSEvent.EventType) in NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: number, pressure: type == .leftMouseDown ? 1 : 0) }
                event(.leftMouseUp).map { NSApp.postEvent($0, atStart: false) }
                event(.leftMouseDown).map(window.sendEvent)
            }
            try? await Task.sleep(for: .seconds(2))
        }
        let report = { (label: String) in
            let active = store.reviewModel
            print("\(label) -> active root \(store.activeReviewRoots[own].map { URL(filePath: $0).lastPathComponent } ?? "own"), \(active.map(describe) ?? "no model"), contents loaded \(active?.selectedDocument.flatMap { active?.contents[$0] } != nil), tabs per repository \(models.map { "\($0.0) \($0.1?.tabs.count ?? -1)" })")
        }
        await click("web", 2)
        report("double-click on web's Committed ExportButton.tsx")
        save(".web.png")
        await click("infra", 2)
        report("double-click on infra's Uncommitted cache.yml")
        save(".infra.png")
        models.first { $0.0 == "billing" }?.1?.open(ReviewDocument(path: "src/export.swift", compare: .committed))
        try? await Task.sleep(for: .seconds(2))
        report("own repo's file opened through its model")
        let webRoot = RepositoryRoot.resolve(tasksReviewFolder + "/web")
        store.reviewRepositoryExpansion[webRoot] = false
        try? await Task.sleep(for: .seconds(1))
        describeRepositories("web collapsed")
        save(".web-collapsed.png")
        store.reviewRepositoryExpansion[webRoot] = nil
        models.first { $0.0 == "infra" }?.1?.comments = [ReviewComment(id: "infra-comment", path: "cache.yml", line: 1, endLine: 1, text: "Pin the cache version.", snippet: "cache: v1")]
        models.first { $0.0 == "billing" }?.1?.comments = [ReviewComment(id: "billing-comment", path: "src/csv.swift", line: 1, endLine: 1, text: "Quote the header row.", snippet: "func csv() {}", compare: .committed)]
        try? await Task.sleep(for: .seconds(1))
        save(".comments.png")
        let log = { (try? String(contentsOfFile: UserDefaults.standard.string(forKey: "snapshotRemoteLog") ?? "", encoding: .utf8)).debugDescription }
        await click("send", 1)
        _ = store.tab(forSession: own)?.terminal.sendKey(.enter)
        try? await Task.sleep(for: .seconds(1))
        print("after clicking Send: comments left \(models.map { "\($0.0) \($0.1?.comments.count ?? -1)" }), log \(log())")
        let infraModel = models.first { $0.0 == "infra" }?.1
        let before = infraModel?.changes?.uncommitted.count ?? -1
        try? "watched\n".write(toFile: tasksReviewFolder + "/infra/watched.txt", atomically: true, encoding: .utf8)
        try? await Task.sleep(for: .seconds(5))
        print("infra uncommitted files before touching its folder \(before), after the watcher reloaded \(infraModel?.changes?.uncommitted.count ?? -1)")
        try? FileManager.default.removeItem(atPath: tasksReviewFolder + "/infra/watched.txt")
    }
}
#else
extension Snapshot {
    static let tasksReviewLinkedRepos = false
}
#endif
