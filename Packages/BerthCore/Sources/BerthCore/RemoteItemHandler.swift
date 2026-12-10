import Foundation

public struct RemoteItemHandler: Sendable {
    public static let repositoryLimit = 12
    static let maxBody = 65_536
    static let maxSearch = 200

    public var repositories: @Sendable () async -> [String]
    public var list: @Sendable (ItemListQuery, String?) async -> ItemListPage?
    public var page: @Sendable (String, Int) async -> ItemPage?
    public var perform: @Sendable ([String]) async -> String?

    @preconcurrency
    public init(
        repositories: @escaping @Sendable () async -> [String],
        list: @escaping @Sendable (ItemListQuery, String?) async -> ItemListPage?,
        page: @escaping @Sendable (String, Int) async -> ItemPage?,
        perform: @escaping @Sendable ([String]) async -> String?
    ) {
        self.repositories = repositories
        self.list = list
        self.page = page
        self.perform = perform
    }

    public func respond(to message: RemoteClientMessage) async -> RemoteServerMessage? {
        switch message {
        case .itemScopes:
            return await .itemScopes(scopes().map(\.wire))

        case let .itemList(scope, state, text, after):
            let request = RemoteServerMessage.itemList(scope: scope, state: state, text: text, after: after, page: nil)
            guard let match = await scopes().first(where: { $0.id == scope }), let state = ItemListQuery.State(rawValue: state), after.map({ $0.count <= 256 }) ?? true else { return request }

            var query = ItemListQuery(scope: match)
            query.state = state
            query.text = String(text.prefix(Self.maxSearch))
            let page = await list(query, after)?.wire
            return .itemList(scope: scope, state: state.rawValue, text: text, after: after, page: page)

        case let .itemPage(repository, number):
            guard Self.isValid(repository, number) else { return .itemPage(repository: repository, number: number, page: nil) }

            return await .itemPage(repository: repository, number: number, page: page(repository, number)?.wire)

        case let .itemAction(repository, number, action):
            return await act(action, repository: repository, number: number)

        default:
            return nil
        }
    }

    static func isValid(_ repository: String, _ number: Int) -> Bool {
        repository.wholeMatch(of: /[A-Za-z0-9_.][A-Za-z0-9_.-]*\/[A-Za-z0-9_.][A-Za-z0-9_.-]*/) != nil && number > 0 && number <= Int(Int32.max)
    }

    private func scopes() async -> [ItemListScope] {
        let named = await repositories().sorted().filter { Self.isValid($0, 1) }.prefix(Self.repositoryLimit)
        return [ItemKind.pullRequest, .issue].flatMap { kind in
            ItemListScope.saved(kind) + named.map { ItemListScope(kind: kind, filter: .repository($0)) }
        }
    }

    private func act(_ action: RemoteItemAction, repository: String, number: Int) async -> RemoteServerMessage {
        let result = { (error: String?, page: ItemPage?) in RemoteServerMessage.itemActionResult(repository: repository, number: number, error: error, page: page?.wire) }
        guard Self.isValid(repository, number) else { return result("That isn’t a valid repository or number", nil) }
        guard let current = await page(repository, number) else { return result("Couldn’t load it from GitHub", nil) }

        let isPullRequest = current.preview.kind == .pullRequest
        let arguments: [String]
        switch action {
        case let .comment(body):
            guard let body = Self.clean(body) else { return result("Write a comment first", current) }

            arguments = ItemAction.comment(repository: repository, number: number, isPullRequest: isPullRequest, body: body)

        case let .approve(body), let .requestChanges(body):
            guard isPullRequest, current.isOpen else { return result("Only an open pull request can be reviewed", current) }
            guard !current.viewerIsAuthor else { return result("You can’t review your own pull request", current) }

            let isApproval = if case .approve = action { true } else { false }
            guard let body = Self.clean(body) ?? (isApproval ? "" : nil) else { return result("Say what needs to change", current) }

            let event = isApproval ? ItemAction.ReviewEvent.approve : .requestChanges
            arguments = current.pendingReviewID.map { ItemAction.submitPendingReview(reviewID: $0, event: event, body: body) }
                ?? ItemAction.review(repository: repository, number: number, event: event, body: body)

        case .close, .reopen:
            let isClosing = action == .close
            guard !isPullRequest else { return result("Pull requests can only be closed or reopened on the Mac", current) }
            guard current.isOpen == isClosing else { return result(isClosing ? "It’s already closed" : "It’s already open", current) }

            arguments = ItemAction.setIssueOpen(repository: repository, number: number, isOpen: !isClosing)
        }
        if let failure = await perform(arguments) { return result(failure, current) }

        return await result(nil, page(repository, number) ?? current)
    }

    private static func clean(_ body: String) -> String? {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        return String(trimmed.prefix(maxBody))
    }
}

extension ItemListScope {
    var wire: RemoteItemScope {
        let isRepository = if case .repository = filter { true } else { false }
        return RemoteItemScope(id: id, kind: kind == .pullRequest ? .pullRequest : .issue, title: title, symbol: symbol, isRepository: isRepository)
    }
}

extension ItemListPage {
    var wire: RemoteItemListPage {
        RemoteItemListPage(
            items: items.map { item in
                RemoteListedItem(kind: item.kind == .pullRequest ? .pullRequest : .issue, repository: item.repository, number: item.number, title: item.title, state: item.state.rawValue, author: item.author, updatedAt: item.updatedAt, labels: item.labels.map(\.name), commentCount: item.commentCount, reviewDecision: item.reviewDecision?.rawValue, checks: item.checks?.rawValue)
            },
            endCursor: endCursor,
            openCount: openCount,
            closedCount: closedCount
        )
    }
}

extension ItemPage {
    var wire: RemoteItemPage {
        let checks = preview.checks.flatMap { checks -> String? in
            if checks.failed > 0 { return "failed" }
            if checks.running > 0 { return "running" }
            return checks.passed > 0 ? "passed" : nil
        }
        return RemoteItemPage(
            kind: preview.kind == .pullRequest ? .pullRequest : .issue,
            repository: preview.repository,
            number: preview.number,
            title: preview.title,
            state: String(describing: preview.state),
            url: preview.url,
            author: preview.author?.login,
            body: preview.body,
            labels: preview.labels.map(\.name),
            reviewDecision: preview.reviewDecision?.rawValue,
            checks: checks,
            additions: preview.additions,
            deletions: preview.deletions,
            changedFiles: preview.changedFiles,
            timeline: timeline.map { entry in
                switch entry.kind {
                case let .comment(body): RemoteItemEntry(id: entry.id, author: entry.author, date: entry.date, kind: "comment", text: body, state: nil)
                case let .review(state, body): RemoteItemEntry(id: entry.id, author: entry.author, date: entry.date, kind: "review", text: body, state: state?.rawValue)
                case let .commit(sha, headline): RemoteItemEntry(id: entry.id, author: entry.author, date: entry.date, kind: "commit", text: "\(sha.prefix(7)) \(headline)", state: nil)
                case let .event(text): RemoteItemEntry(id: entry.id, author: entry.author, date: entry.date, kind: "event", text: text, state: nil)
                }
            },
            isOpen: isOpen,
            canReview: preview.kind == .pullRequest && isOpen && !viewerIsAuthor
        )
    }
}
