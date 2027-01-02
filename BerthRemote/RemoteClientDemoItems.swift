#if DEBUG
import Foundation

extension RemoteClient {
    private static let demoItems: [RemoteListedItem] = {
        let now = Date.now
        return [
            RemoteListedItem(kind: .pullRequest, repository: "acme/fieldnotes", number: 142, title: "Keep the activity feed anchored when a new entry arrives", state: "open", author: "mara", updatedAt: now.addingTimeInterval(-3600), labels: ["bug", "feed"], commentCount: 4, reviewDecision: "CHANGES_REQUESTED", checks: "failed"),
            RemoteListedItem(kind: .pullRequest, repository: "acme/atlas-api", number: 67, title: "Sketch the offline cache", state: "draft", author: "jun", updatedAt: now.addingTimeInterval(-7200), labels: [], commentCount: 0, reviewDecision: nil, checks: "running"),
            RemoteListedItem(kind: .pullRequest, repository: "acme/fieldnotes", number: 139, title: "Rank journal search by tag", state: "open", author: "you", updatedAt: now.addingTimeInterval(-86_400), labels: ["search"], commentCount: 2, reviewDecision: "APPROVED", checks: "passed"),
            RemoteListedItem(kind: .pullRequest, repository: "acme/tidewater", number: 83, title: "Retire the old height table", state: "merged", author: "jun", updatedAt: now.addingTimeInterval(-3 * 86_400), labels: ["cleanup"], commentCount: 1, reviewDecision: "APPROVED", checks: "passed"),
            RemoteListedItem(kind: .issue, repository: "acme/fieldnotes", number: 377, title: "Export fails for entries with attachments", state: "open", author: "mara", updatedAt: now.addingTimeInterval(-5400), labels: ["bug", "export"], commentCount: 3, reviewDecision: nil, checks: nil),
            RemoteListedItem(kind: .issue, repository: "acme/tidewater", number: 21, title: "Tide chart labels overlap", state: "open", author: "jun", updatedAt: now.addingTimeInterval(-2 * 86_400), labels: ["design"], commentCount: 0, reviewDecision: nil, checks: nil),
            RemoteListedItem(kind: .issue, repository: "acme/fieldnotes", number: 301, title: "Dark mode flashes on launch", state: "completed", author: "mara", updatedAt: now.addingTimeInterval(-6 * 86_400), labels: [], commentCount: 6, reviewDecision: nil, checks: nil),
        ]
    }()

    private static let demoScopes = [
        RemoteItemScope(id: "pr:review", kind: .pullRequest, title: "Review Requested", symbol: "eye", isRepository: false),
        RemoteItemScope(id: "pr:mine", kind: .pullRequest, title: "Mine", symbol: "person", isRepository: false),
        RemoteItemScope(id: "pr:acme/fieldnotes", kind: .pullRequest, title: "acme/fieldnotes", symbol: "shippingbox", isRepository: true),
        RemoteItemScope(id: "issue:assigned", kind: .issue, title: "Assigned to you", symbol: "person.crop.circle", isRepository: false),
        RemoteItemScope(id: "issue:acme/fieldnotes", kind: .issue, title: "acme/fieldnotes", symbol: "shippingbox", isRepository: true),
    ]

    func demoItemReply(to message: RemoteClientMessage) -> RemoteServerMessage? {
        switch message {
        case .itemScopes:
            return .itemScopes(Self.demoScopes)

        case .subscribe("demo-new"):
            return .transcript(sessionID: "demo-new", entries: [], isContinuation: false, queued: nil, dequeued: nil, activity: nil, earlierStart: nil)

        case .startItem:
            return .notice(message: "Started")

        case let .itemList(scope, state, text, after):
            let kind = Self.demoScopes.first { $0.id == scope }?.kind
            let repository = scope.split(separator: ":").last.map(String.init)
            let matches = Self.demoItems.filter { item in
                item.kind == kind && (repository?.contains("/") != true || item.repository == repository) && (text.isEmpty || item.title.localizedStandardContains(text))
            }
            let isOpen = { (item: RemoteListedItem) in item.state == "open" || item.state == "draft" }
            let shown = matches.filter { isOpen($0) == (state == "open") }
            return .itemList(scope: scope, state: state, text: text, after: after, page: RemoteItemListPage(items: shown, endCursor: nil, openCount: matches.count { isOpen($0) }, closedCount: matches.count { !isOpen($0) }))

        case let .itemPage(repository, number):
            return .itemPage(repository: repository, number: number, page: Self.demoItemPage(repository: repository, number: number))

        case let .itemAction(repository, number, action):
            let key = ItemKey(repository: repository, number: number)
            guard case let .loaded(page)? = itemPages[key] else { return .itemActionResult(repository: repository, number: number, error: "Couldn’t load it from GitHub", page: nil) }

            let now = Date.now
            let entry = switch action {
            case let .comment(text): RemoteItemEntry(id: 900, author: "you", date: now, kind: "comment", text: text, state: nil)
            case let .approve(text): RemoteItemEntry(id: 900, author: "you", date: now, kind: "review", text: text, state: "APPROVED")
            case let .requestChanges(text): RemoteItemEntry(id: 900, author: "you", date: now, kind: "review", text: text, state: "CHANGES_REQUESTED")
            case .close: RemoteItemEntry(id: 900, author: "you", date: now, kind: "event", text: "closed this", state: nil)
            case .reopen: RemoteItemEntry(id: 900, author: "you", date: now, kind: "event", text: "reopened this", state: nil)
            }
            let isOpen = switch action {
            case .close: false
            case .reopen: true
            default: page.isOpen
            }
            let updated = RemoteItemPage(kind: page.kind, repository: repository, number: number, title: page.title, state: isOpen ? "open" : "completed", url: page.url, author: page.author, body: page.body, labels: page.labels, reviewDecision: page.reviewDecision, checks: page.checks, additions: page.additions, deletions: page.deletions, changedFiles: page.changedFiles, timeline: page.timeline + [entry], isOpen: isOpen, canReview: page.canReview)
            return .itemActionResult(repository: repository, number: number, error: nil, page: updated)

        default:
            return nil
        }
    }

    func answerDemoProject(_ message: RemoteClientMessage) -> Bool {
        let (request, changed): (UUID, [RemoteProject]) = switch message {
        case let .createProject(request, folder, agent):
            (request, projects + [RemoteProject(id: UUID(), name: URL(filePath: folder).lastPathComponent, sessionID: agent == "claude" ? "demo-new" : nil, decisions: [], tasks: [], waiting: false, folder: folder, agent: agent)])

        case let .projectPrompt(id, request, _):
            (request, projects.map { $0.id == id ? RemoteProject(id: id, name: $0.name, sessionID: "demo-new", decisions: [], tasks: [], waiting: false, folder: $0.folder, agent: $0.agent) : $0 })

        case let .removeProject(request, id):
            (request, projects.filter { $0.id != id })

        default:
            (UUID(), projects)
        }
        guard changed != projects else { return false }

        let startsLater = if case .projectPrompt = message { true } else { false }
        Task {
            try? await Task.sleep(for: .seconds(1))
            if startsLater { demoApply(.projectResult(request: request, error: nil)) }
            try? await Task.sleep(for: .seconds(startsLater ? 3 : 0))
            demoApply(.sessions(groups: groups, folders: folders, features: features, projects: changed))
            if !startsLater { demoApply(.projectResult(request: request, error: nil)) }
        }
        return true
    }

    private static func demoItemPage(repository: String, number: Int) -> RemoteItemPage? {
        guard let item = demoItems.first(where: { $0.repository == repository && $0.number == number }), let url = URL(string: "https://example.invalid/\(repository)/\(item.kind == .pullRequest ? "pull" : "issues")/\(number)") else { return nil }

        let isPullRequest = item.kind == .pullRequest
        let isOpen = item.state == "open" || item.state == "draft"
        let now = Date.now
        let timeline = [
            RemoteItemEntry(id: 1, author: item.author, date: now.addingTimeInterval(-86_400), kind: "comment", text: isPullRequest ? "Rebased on main. The feed now keeps its anchor when a **new entry** arrives while you scroll." : "I can reproduce this with any entry that has a PDF attached.", state: nil),
            RemoteItemEntry(id: 2, author: "jun", date: now.addingTimeInterval(-43_200), kind: isPullRequest ? "review" : "comment", text: isPullRequest ? "The anchor resets when the list reloads. Can you cover that case?" : "Looks like the exporter skips the attachment directory.", state: isPullRequest ? "CHANGES_REQUESTED" : nil),
            RemoteItemEntry(id: 3, author: item.author, date: now.addingTimeInterval(-7200), kind: isPullRequest ? "commit" : "event", text: isPullRequest ? "a1b2c3d Keep the anchor across reloads" : "added the bug label", state: nil),
        ]
        return RemoteItemPage(kind: item.kind, repository: repository, number: number, title: item.title, state: item.state, url: url, author: item.author, body: "The feed jumps to the top when a new entry arrives.\n\n- Scroll down a few rows\n- Wait for a new entry\n- The list jumps", labels: item.labels, reviewDecision: item.reviewDecision, checks: item.checks, additions: isPullRequest ? 84 : nil, deletions: isPullRequest ? 12 : nil, changedFiles: isPullRequest ? 5 : nil, timeline: timeline, isOpen: isOpen, canReview: isPullRequest && isOpen && item.author != "you")
    }
}
#endif
