#if DEBUG
import AppKit
import BerthCore
import Foundation

extension Snapshot {
    static let segment: SidebarSegment? = UserDefaults.standard.string(forKey: "snapshotSegment").map { name in
        name == "prs" ? .pullRequests : SidebarSegment(rawValue: name) ?? .sessions
    }

    static let opensSegmentItem = UserDefaults.standard.bool(forKey: "snapshotSegmentOpen")

    @MainActor
    static func prepareSegmentAndRemote(store: Store) async {
        if UserDefaults.standard.bool(forKey: "snapshotRemote") { store.remote.update() }
        itemPageSessions?.prepare(store: store)
        let target = segment ?? .sessions
        store.sidebarSegment = target
        if UserDefaults.standard.string(forKey: "snapshotSegment") == "projects" { await prepareProjects(store: store) }
        guard let kind = target.itemKind, opensSegmentItem else { return }

        store.showItem(kind == .pullRequest ? ItemReference(repository: "alder-labs/ledger", number: 4837, isPullRequest: true) : ItemReference(repository: "alder-labs/ledger", number: 4902, isPullRequest: false))
    }

    /// Projects bound to the Tasks First sessions and to the Conversation fixture, which `snapshotConversation` opens.
    @MainActor
    private static func prepareProjects(store: Store) async {
        var commerce = FolderProject(folder: "/Users/avi/Repos/Commerce", agent: .claude, sessions: [conversationSession])
        if !UserDefaults.standard.bool(forKey: "snapshotProjectEmpty") {
            try? commerce.updateTask(ControlProjectTask(key: "api", status: "done", title: "Update billing API", pullRequests: ["https://github.com/alder-labs/billing/pull/42"]))
            try? commerce.updateTask(ControlProjectTask(key: "web", status: "doing", title: "Verify web export", pullRequests: ["https://github.com/alder-labs/web/pull/118", "https://github.com/alder-labs/infra/pull/9"]))
            try? commerce.updateTask(ControlProjectTask(key: "clients", status: "blocked", title: "Retire the old endpoint"))
            try? commerce.updateTask(ControlProjectTask(key: "docs", status: "todo", title: "Publish migration guide"))
        }
        if UserDefaults.standard.bool(forKey: "snapshotProjectQuestion") {
            try? commerce.setQuestions(["Keep the old export endpoint for one more release? Two clients still use it. I recommend keeping it until they upgrade."])
        }
        store.folderProjects = [
            commerce,
            FolderProject(folder: "/Users/avi/Repos/Studio", agent: .claude, sessions: ["b1"]),
            FolderProject(folder: "/Users/avi/Repos/Infrastructure", agent: .claude, sessions: ["l2"]),
            FolderProject(folder: "/Users/avi/Repos/Website", agent: .codex),
        ]
        let fixtures: [(String, Int, PullRequestState, PullRequestChecks.State?)] = [("billing", 42, .merged, nil), ("web", 118, .open, .failed)]
        store.injectLinkedPullRequests(Dictionary(uniqueKeysWithValues: fixtures.compactMap { repository, number, state, checks in
            URL(string: "https://github.com/alder-labs/\(repository)/pull/\(number)").map { (PullRequestLink(repository: "alder-labs/\(repository)", number: number), PullRequest(number: number, url: $0, title: "Export \(repository)", state: state, checks: checks)) }
        }))
        await prepareMachineProject(store: store)
    }

    /// Another Mac with one project, filled from the messages its server sends and never connected to.
    @MainActor
    private static func prepareMachineProject(store: Store) async {
        guard let url = URL(string: "ws://127.0.0.1:9") else { return }

        store.machines.connect(to: Machine(id: UUID(), name: "Mac mini", url: url)) { nil }
        guard let connection = store.machines.connections.first else { return }

        connection.disconnect()
        let pullRequest = RemotePullRequest(number: 73, state: "Open", url: URL(string: "https://github.com/alder-labs/infra/pull/73") ?? url, checks: "passed")
        let project = RemoteProject(id: UUID(), name: "Platform", sessionID: "platform", decisions: [], tasks: [
            ProjectTask(id: "infra", state: .doing, title: "Prepare the new cluster", pullRequests: [pullRequest]),
            ProjectTask(id: "alerts", state: .done, title: "Route alerts to the new channel"),
        ], waiting: false, folder: "/Users/avi/Repos/Platform", agent: "claude")
        connection.apply(.sessions(groups: [], folders: [], features: [RemoteLibrary.feature, RemoteProjectFeature.name], projects: [project]))
        connection.apply(.launchOptions(RemoteLaunchOptions(agents: [RemoteLaunchAgent(id: "claude", name: "Claude", asset: "HarnessClaude", worktreeFolders: [])], defaultAgent: "claude", startsInWorktree: false)))
        await store.launcherFoldersTask?.value
        store.launcherFolders = ["/Users/avi", "/Users/avi/Repos/Platform/infra", "/Users/avi/Repos/Platform/alerts", "/Users/avi/Repos/Commerce/billing"].map { Launcher.Folder(path: MachinePath.wrapped($0, on: connection.machine.name), sessions: 1, lastActivity: nil) }
        let session = SessionSummary(id: "platform", cwd: MachinePath.wrapped("/Users/avi/Repos/Platform", on: connection.machine.name), title: "Move the nightly import", lastActivity: .now - 720)
        connection.apply(.mac(.library(RemoteLibrary(home: "/Users/avi", sessionIDs: [session.id], changed: [session], live: [], compacting: [], tabs: [], marks: [:], roots: [:], repositories: [:]))))
        if UserDefaults.standard.string(forKey: "snapshotMachineProject") == "open" { store.activate(.project(project.id)) }
    }

    static func itemListPage(for query: ItemListQuery) -> ItemListPage {
        let now = Date.now
        func item(_ kind: ItemKind, _ repository: String, _ number: Int, _ title: String, _ state: ListedItem.State, by author: String, hours: Double, labels: [(String, String)] = [], comments: Int = 0, review: InboxPullRequest.ReviewDecision? = nil, checks: PullRequestChecks.State? = nil) -> ListedItem {
            ListedItem(kind: kind, repository: repository, number: number, url: URL(string: "https://github.com/\(repository)/\(kind == .pullRequest ? "pull" : "issues")/\(number)")!, title: title, state: state, author: author, createdAt: now - hours * 3600, updatedAt: now - hours * 1800, labels: labels.map { ListedItem.Label(name: $0.0, color: $0.1) }, commentCount: comments, reviewDecision: review, checks: checks)
        }
        let bug = ("bug", "d73a4a")
        let all: [ListedItem] = query.scope.kind == .pullRequest ? [
            item(.pullRequest, "alder-labs/ledger", 4837, "Round half up in the ledger reconciliation", .open, by: "marin-cole", hours: 2, labels: [("billing", "b60205"), bug], comments: 7, review: .changesRequested, checks: .failed),
            item(.pullRequest, "berth-snapshot-fixtures/web", 412, "Fix the usage export timeout", .open, by: "gustaf", hours: 26, labels: [bug], comments: 2, review: .reviewRequired, checks: .failed),
            item(.pullRequest, "berth-snapshot-fixtures/berth", 812, "Refresh the Live Activity push token", .open, by: "mara", hours: 30, labels: [("ios", "1d76db")], comments: 4, review: .approved, checks: .passed),
            item(.pullRequest, "berth-snapshot-fixtures/berth-remote", 131, "Polish the Live Activity", .draft, by: "gustaf", hours: 120, checks: .running),
            item(.pullRequest, "berth-snapshot-fixtures/crew", 57, "Add Antigravity provider fixtures", .open, by: "lena", hours: 200, labels: [("tests", "0e8a16")], comments: 1, review: .approved, checks: .passed),
            item(.pullRequest, "alder-labs/ledger", 4790, "Move settlement exports to the nightly job", .merged, by: "jonas", hours: 300, comments: 3, checks: .passed),
            item(.pullRequest, "alder-labs/ledger", 4712, "Drop the legacy reconciliation endpoint", .closed, by: "ren-owens", hours: 500),
        ] : [
            item(.issue, "alder-labs/ledger", 4902, "Export fails for ledgers with more than 10,000 rows", .open, by: "inez-park", hours: 5, labels: [bug, ("exports", "5319e7")], comments: 3),
            item(.issue, "berth-snapshot-fixtures/web", 412, "Usage export fails on CI", .open, by: "mara", hours: 28, labels: [bug], comments: 1),
            item(.issue, "alder-labs/ledger", 4821, "Ledger and settlement export disagree by a cent", .open, by: "gustaf", hours: 72, labels: [("billing", "b60205")], comments: 5),
            item(.issue, "berth-snapshot-fixtures/crew", 91, "Webhook signatures fail after key rotation", .open, by: "lena", hours: 96, labels: [("security", "e99695")], comments: 5),
            item(.issue, "alder-labs/ledger", 4655, "Invoice PDF fonts missing", .completed, by: "jonas", hours: 400, comments: 2),
            item(.issue, "alder-labs/ledger", 4501, "Support a second currency in exports", .notPlanned, by: "inez-park", hours: 800),
        ]
        let text = query.text.lowercased()
        let matching = all.filter { item in
            (query.state == .open ? [.open, .draft].contains(item.state) : ![.open, .draft].contains(item.state))
                && (query.author.map { $0 == item.author } ?? true)
                && (query.label.map { label in item.labels.contains { $0.name == label } } ?? true)
                && (text.isEmpty || item.title.lowercased().contains(text))
        }
        let open = all.count { [.open, .draft].contains($0.state) }
        return ItemListPage(items: matching, endCursor: nil, openCount: open, closedCount: all.count - open)
    }

    static func itemCounts(for scopes: [ItemListScope]) -> [ItemListScope: ItemListCounts] {
        Dictionary(uniqueKeysWithValues: scopes.enumerated().map { index, scope in
            (scope, ItemListCounts(open: 1 + (index * 3) % 5, closed: (index * 7) % 6))
        })
    }

    @MainActor
    static func segmentBackdropPasses(store: Store, window: NSWindow) async -> Bool {
        guard UserDefaults.standard.bool(forKey: "snapshotSegmentBackdrop") else { return true }

        func capture() async -> (image: CGImage, split: CGRect)? {
            try? await Task.sleep(for: .seconds(1))
            func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
            guard let image = image(of: window), let split = window.contentView.flatMap({ descendants($0).first { $0.identifier?.rawValue == "terminalSplit" } }) else { return nil }

            return (image, split.convert(split.bounds, to: nil))
        }
        func color(of image: CGImage, at point: CGPoint) -> [UInt8] {
            let scale = CGFloat(image.width) / window.frame.width
            var pixel = [UInt8](repeating: 0, count: 4)
            pixel.withUnsafeMutableBytes { buffer in
                let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                context?.draw(image, in: CGRect(x: -(point.x * scale).rounded(.down), y: -(point.y * scale).rounded(.down), width: CGFloat(image.width), height: CGFloat(image.height)))
            }
            return pixel
        }
        let target = store.sidebarSegment
        store.sidebarSegment = .sessions
        let sessions = await capture()
        store.sidebarSegment = target
        guard let sessions, let items = await capture() else {
            print("segment backdrop \(target.rawValue) FAIL no capture")
            return false
        }

        let split = items.split
        let title = CGPoint(x: split.midX, y: window.frame.height - 4)
        let besideList = CGPoint(x: split.minX - 4, y: split.midY)
        let listGap = CGPoint(x: split.minX + 404, y: split.midY)
        let checks = [("title strip", title, title), ("beside list", besideList, besideList), ("list gap", listGap, besideList)].map { name, point, reference in
            let expected = color(of: sessions.image, at: reference)
            let shown = color(of: items.image, at: point)
            let passes = zip(expected, shown).allSatisfy { abs(Int($0) - Int($1)) <= 2 }
            let hex = { (pixel: [UInt8]) in pixel.map { String(format: "%02x", $0) }.joined() }
            print("segment backdrop \(target.rawValue) \(name) at \(Int(point.x)),\(Int(window.frame.height - point.y)) sessions #\(hex(expected)) shown #\(hex(shown)) \(passes ? "PASS" : "FAIL")")
            return passes
        }
        let passes = !checks.contains(false)
        print("segment backdrop \(target.rawValue) \(passes ? "PASS" : "FAIL")")
        return passes
    }

    @MainActor
    static func probeItemKeys(store: Store, window: NSWindow) async {
        func press(_ characters: String, keyCode: UInt16) {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode) else { return }

            window.sendEvent(event)
        }
        func state(_ label: String) {
            print("item keys \(label): segment \(store.sidebarSegment.rawValue) cursor \(store.itemLists.cursorID ?? "-") opened \(store.itemLists.opened.map { "\($0.repository)#\($0.number)" } ?? "-") responder \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "-")")
        }
        store.sidebarSegment = .pullRequests
        store.itemLists.opened = nil
        store.itemLists.cursorID = nil
        try? await Task.sleep(for: .seconds(1))
        state("opened list")
        let down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        let up = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        for (label, characters, code) in [("down", down, UInt16(125)), ("down", down, 125), ("up", up, 126), ("return", "\r", 36)] {
            press(characters, keyCode: code)
            try? await Task.sleep(for: .milliseconds(300))
            state(label)
        }
    }
}
#endif
