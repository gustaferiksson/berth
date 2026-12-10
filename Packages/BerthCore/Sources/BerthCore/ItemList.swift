import Foundation

public enum ItemKind: String, Sendable, Codable, Hashable {
    case pullRequest, issue
}

public struct ItemListScope: Sendable, Codable, Hashable, Identifiable {
    public enum Filter: Sendable, Codable, Hashable {
        case reviewRequested, mine, assigned, mentioned
        case repository(String)
    }

    public let kind: ItemKind
    public let filter: Filter

    public init(kind: ItemKind, filter: Filter) {
        self.kind = kind
        self.filter = filter
    }

    public static let pullRequests = [Filter.reviewRequested, .mine, .assigned, .mentioned].map { Self(kind: .pullRequest, filter: $0) }
    public static let issues = [Filter.assigned, .mine, .mentioned].map { Self(kind: .issue, filter: $0) }

    public static func saved(_ kind: ItemKind) -> [Self] {
        kind == .pullRequest ? pullRequests : issues
    }

    public var id: String {
        switch filter {
        case .reviewRequested: "\(kind.rawValue):review"
        case .mine: "\(kind.rawValue):mine"
        case .assigned: "\(kind.rawValue):assigned"
        case .mentioned: "\(kind.rawValue):mentioned"
        case let .repository(name): "\(kind.rawValue):repo:\(name.lowercased())"
        }
    }

    public var title: String {
        switch filter {
        case .reviewRequested: "Review Requested"
        case .mine: kind == .pullRequest ? "Your Pull Requests" : "Created by You"
        case .assigned: "Assigned to You"
        case .mentioned: "Mentioned"
        case let .repository(name): name
        }
    }

    public var symbol: String {
        switch filter {
        case .reviewRequested: "eye"
        case .mine: "person"
        case .assigned: "tray"
        case .mentioned: "bubble"
        case .repository: "folder"
        }
    }

    var qualifier: String {
        let type = kind == .pullRequest ? "is:pr" : "is:issue"
        let scope = switch filter {
        case .reviewRequested: "review-requested:@me"
        case .mine: "author:@me"
        case .assigned: "assignee:@me"
        case .mentioned: "mentions:@me"
        case let .repository(name): "repo:\(name)"
        }
        return "\(type) archived:false \(scope)"
    }
}

public struct ItemListQuery: Sendable, Hashable {
    public enum State: String, Sendable, Hashable, CaseIterable {
        case open, closed
    }

    public enum Sort: String, Sendable, Hashable, CaseIterable {
        case newest, oldest, recentlyUpdated, mostCommented

        public var title: String {
            switch self {
            case .newest: "Newest"
            case .oldest: "Oldest"
            case .recentlyUpdated: "Recently updated"
            case .mostCommented: "Most commented"
            }
        }

        var qualifier: String {
            switch self {
            case .newest: "sort:created-desc"
            case .oldest: "sort:created-asc"
            case .recentlyUpdated: "sort:updated-desc"
            case .mostCommented: "sort:comments-desc"
            }
        }
    }

    public var scope: ItemListScope
    public var state = State.open
    public var text = ""
    public var author: String?
    public var label: String?
    public var sort = Sort.newest

    public init(scope: ItemListScope) {
        self.scope = scope
    }

    public var key: String {
        [scope.id, state.rawValue, text, author ?? "", label ?? "", sort.rawValue].joined(separator: "\u{1F}")
    }

    func searchString(state: State) -> String {
        let filters = [author.map { "author:\($0)" }, label.map { "label:\"\($0.replacing("\"", with: ""))\"" }].compactMap(\.self)
        let free = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return ([scope.qualifier, "is:\(state.rawValue)"] + filters + (free.isEmpty ? [] : [free]) + [sort.qualifier]).joined(separator: " ")
    }
}

public struct ListedItem: Sendable, Codable, Hashable, Identifiable {
    public enum State: String, Sendable, Codable {
        case open, draft, merged, closed, completed, notPlanned
    }

    public struct Label: Sendable, Codable, Hashable {
        public let name: String
        public let color: String

        public init(name: String, color: String) {
            self.name = name
            self.color = color
        }
    }

    public let kind: ItemKind
    public let repository: String
    public let number: Int
    public let url: URL
    public let title: String
    public let state: State
    public let author: String?
    public let createdAt: Date
    public let updatedAt: Date
    public let labels: [Label]
    public let commentCount: Int
    public let reviewDecision: InboxPullRequest.ReviewDecision?
    public let checks: PullRequestChecks.State?

    public init(kind: ItemKind, repository: String, number: Int, url: URL, title: String, state: State, author: String?, createdAt: Date, updatedAt: Date, labels: [Label], commentCount: Int, reviewDecision: InboxPullRequest.ReviewDecision?, checks: PullRequestChecks.State?) {
        self.kind = kind
        self.repository = repository
        self.number = number
        self.url = url
        self.title = title
        self.state = state
        self.author = author
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.labels = labels
        self.commentCount = commentCount
        self.reviewDecision = reviewDecision
        self.checks = checks
    }

    public var id: String { "\(repository.lowercased())#\(number)" }
}

public struct ItemListPage: Sendable, Codable, Equatable {
    public var items: [ListedItem]
    public var endCursor: String?
    public var openCount: Int
    public var closedCount: Int

    public init(items: [ListedItem], endCursor: String?, openCount: Int, closedCount: Int) {
        self.items = items
        self.endCursor = endCursor
        self.openCount = openCount
        self.closedCount = closedCount
    }

    public var hasMore: Bool { endCursor != nil }

    public func appending(_ next: Self) -> Self {
        var seen = Set(items.map(\.id))
        return Self(items: items + next.items.filter { seen.insert($0.id).inserted }, endCursor: next.endCursor, openCount: next.openCount, closedCount: next.closedCount)
    }
}

public struct ItemListCounts: Sendable, Codable, Equatable {
    public var open: Int
    public var closed: Int

    public init(open: Int, closed: Int) {
        self.open = open
        self.closed = closed
    }
}

public enum ItemList {
    public static let pageSize = 50

    private static let pullRequestFields = "... on PullRequest { number title url isDraft state merged createdAt updatedAt author { login } repository { nameWithOwner } labels(first: 4) { nodes { name color } } comments { totalCount } reviewDecision statusCheckRollup { state } }"
    private static let issueFields = "... on Issue { number title url state stateReason createdAt updatedAt author { login } repository { nameWithOwner } labels(first: 4) { nodes { name color } } comments { totalCount } }"

    public static func arguments(for query: ItemListQuery, after cursor: String? = nil) -> [String] {
        let fields = query.scope.kind == .pullRequest ? pullRequestFields : issueFields
        let document = """
        query($list: String!, $open: String!, $closed: String!, $after: String) {
          list: search(query: $list, type: ISSUE, first: \(pageSize), after: $after) { pageInfo { hasNextPage endCursor } nodes { \(fields) } }
          open: search(query: $open, type: ISSUE, first: 0) { issueCount }
          closed: search(query: $closed, type: ISSUE, first: 0) { issueCount }
        }
        """
        let after = cursor.map { ["-f", "after=\($0)"] } ?? []
        return ["api", "graphql", "-f", "query=\(document)", "-f", "list=\(query.searchString(state: query.state))", "-f", "open=\(query.searchString(state: .open))", "-f", "closed=\(query.searchString(state: .closed))"] + after + ["--hostname", "github.com"]
    }

    public static func countArguments(for scopes: [ItemListScope]) -> [String] {
        let aliases = scopes.enumerated().flatMap { index, scope in
            ItemListQuery.State.allCases.map { state in
                "a\(index)\(state.rawValue): search(query: \"\(scope.qualifier) is:\(state.rawValue)\", type: ISSUE, first: 0) { issueCount }"
            }
        }
        return ["api", "graphql", "-f", "query=query { \(aliases.joined(separator: " ")) }", "--hostname", "github.com"]
    }

    private struct Response: Decodable {
        struct Login: Decodable {
            let login: String
        }

        struct Repository: Decodable {
            let nameWithOwner: String
        }

        struct Labels: Decodable {
            let nodes: [ListedItem.Label?]
        }

        struct Total: Decodable {
            let totalCount: Int
        }

        struct Rollup: Decodable {
            let state: String
        }

        struct Count: Decodable {
            let issueCount: Int
        }

        struct Search: Decodable {
            struct PageInfo: Decodable {
                let hasNextPage: Bool
                let endCursor: String?
            }

            struct Node: Decodable {
                let number: Int?
                let title: String?
                let url: URL?
                let state: String?
                let stateReason: String?
                let isDraft: Bool?
                let createdAt: Date?
                let updatedAt: Date?
                let author: Login?
                let repository: Repository?
                let labels: Labels?
                let comments: Total?
                let reviewDecision: String?
                let statusCheckRollup: Rollup?
            }

            let pageInfo: PageInfo?
            let nodes: [Node?]?
        }

        struct QueryError: Decodable {
            let message: String
        }

        let data: [String: Search?]?
        let errors: [QueryError]?
    }

    private struct CountResponse: Decodable {
        let data: [String: Response.Count?]?
        let errors: [Response.QueryError]?
    }

    private struct ListResponse: Decodable {
        struct Data: Decodable {
            let list: Response.Search?
            let open: Response.Count?
            let closed: Response.Count?
        }

        let data: Data?
        let errors: [Response.QueryError]?
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public static func parse(_ output: Data, kind: ItemKind) -> ItemListPage? {
        guard let response = try? decoder.decode(ListResponse.self, from: output), let data = response.data, response.errors?.isEmpty != false,
              let list = data.list, let open = data.open, let closed = data.closed else { return nil }

        let items = (list.nodes ?? []).compactMap { node -> ListedItem? in
            guard let node, let number = node.number, let title = node.title, let url = node.url, let repository = node.repository?.nameWithOwner,
                  let createdAt = node.createdAt, let updatedAt = node.updatedAt else { return nil }

            let state: ListedItem.State = switch (node.state, kind) {
            case (_, .pullRequest) where node.state == "MERGED": .merged
            case (_, .pullRequest) where node.state == "CLOSED": .closed
            case (_, .pullRequest): node.isDraft == true ? .draft : .open
            case ("CLOSED", .issue): node.stateReason == "NOT_PLANNED" ? .notPlanned : .completed
            default: .open
            }
            return ListedItem(
                kind: kind,
                repository: repository,
                number: number,
                url: url,
                title: title,
                state: state,
                author: node.author?.login,
                createdAt: createdAt,
                updatedAt: updatedAt,
                labels: (node.labels?.nodes ?? []).compactMap(\.self),
                commentCount: node.comments?.totalCount ?? 0,
                reviewDecision: node.reviewDecision.flatMap(InboxPullRequest.ReviewDecision.init),
                checks: node.statusCheckRollup.map { PullRequestChecks.State($0.state) }
            )
        }
        let cursor = list.pageInfo?.hasNextPage == true ? list.pageInfo?.endCursor : nil
        return ItemListPage(items: items, endCursor: cursor, openCount: open.issueCount, closedCount: closed.issueCount)
    }

    public static func parseCounts(_ output: Data, scopes: [ItemListScope]) -> [ItemListScope: ItemListCounts]? {
        guard let response = try? decoder.decode(CountResponse.self, from: output), let data = response.data, response.errors?.isEmpty != false else { return nil }

        return Dictionary(uniqueKeysWithValues: scopes.enumerated().compactMap { index, scope in
            guard let open = data["a\(index)open"] ?? nil, let closed = data["a\(index)closed"] ?? nil else { return nil }

            return (scope, ItemListCounts(open: open.issueCount, closed: closed.issueCount))
        })
    }
}

public struct ItemListCache: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var page: ItemListPage
        public var fetchedAt: Date

        public init(page: ItemListPage, fetchedAt: Date) {
            self.page = page
            self.fetchedAt = fetchedAt
        }
    }

    public static var schema: Int { 1 }
    public static var lifetime: TimeInterval { 120 }
    public static var retention: TimeInterval { 7 * 24 * 3600 }

    public var schemaVersion = Self.schema
    public var pages: [String: Entry] = [:]
    public var counts: [ItemListScope: ItemListCounts] = [:]

    public init() {}

    public static func isFresh(_ entry: Entry, now: Date) -> Bool {
        now.timeIntervalSince(entry.fetchedAt) < lifetime
    }

    public mutating func prune(now: Date) {
        pages = pages.filter { now.timeIntervalSince($0.value.fetchedAt) < Self.retention }
    }

    public static func load(from url: URL) -> Self {
        guard let data = try? Data(contentsOf: url), let cache = try? JSONDecoder().decode(Self.self, from: data), cache.schemaVersion == schema else { return Self() }

        return cache
    }

    public func save(to url: URL) {
        guard let data = try? JSONEncoder().encode(self) else { return }

        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
