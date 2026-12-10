import Foundation

public struct ItemPage: Sendable, Equatable {
    public struct ChangedFile: Sendable, Equatable {
        public let path: String
        public let additions: Int
        public let deletions: Int
        public let changeType: String

        public init(path: String, additions: Int, deletions: Int, changeType: String) {
            self.path = path
            self.additions = additions
            self.deletions = deletions
            self.changeType = changeType
        }
    }

    public struct TimelineEntry: Sendable, Equatable, Identifiable {
        public enum Kind: Sendable, Equatable {
            case comment(body: String)
            case review(state: ItemPreview.Reviewer.State?, body: String)
            case commit(sha: String, headline: String)
            case event(String)
        }

        public let id: Int
        public let author: String?
        public let date: Date?
        public let kind: Kind

        public init(id: Int, author: String?, date: Date?, kind: Kind) {
            self.id = id
            self.author = author
            self.date = date
            self.kind = kind
        }
    }

    public struct ProjectStatus: Sendable, Equatable {
        public let project: String
        public let status: String?

        public init(project: String, status: String?) {
            self.project = project
            self.status = status
        }
    }

    public enum MergeMethod: String, Sendable, CaseIterable {
        case squash, merge, rebase

        public var title: String {
            switch self {
            case .squash: "Squash and merge"
            case .merge: "Create a merge commit"
            case .rebase: "Rebase and merge"
            }
        }
    }

    public enum MergeState: String, Sendable {
        case clean = "CLEAN"
        case blocked = "BLOCKED"
        case behind = "BEHIND"
        case conflicts = "DIRTY"
        case unstable = "UNSTABLE"
        case draft = "DRAFT"
        case unknown

        public init(_ rawValue: String?) {
            self = rawValue.flatMap(Self.init(rawValue:)) ?? .unknown
        }

        public var summary: String? {
            switch self {
            case .clean: "Ready to merge"
            case .blocked: "Blocked by required reviews or checks"
            case .behind: "Behind the base branch"
            case .conflicts: "Has conflicts with the base branch"
            case .unstable: "Some checks are failing"
            case .draft: "Still a draft"
            case .unknown: nil
            }
        }
    }

    public let preview: ItemPreview
    public let viewer: String?
    public let files: [ChangedFile]
    public let timeline: [TimelineEntry]
    public let projectStatuses: [ProjectStatus]
    public let mergeMethods: [MergeMethod]
    public let mergeState: MergeState
    public let pendingReviewID: String?
    public let commitCount: Int?

    public var viewerIsAuthor: Bool {
        guard let viewer, let author = preview.author?.login else { return false }

        return viewer.lowercased() == author.lowercased()
    }

    public var isOpen: Bool { preview.state == .open || preview.state == .draft }

    public init(
        preview: ItemPreview,
        viewer: String? = nil,
        files: [ChangedFile] = [],
        timeline: [TimelineEntry] = [],
        projectStatuses: [ProjectStatus] = [],
        mergeMethods: [MergeMethod] = [],
        mergeState: MergeState = .unknown,
        pendingReviewID: String? = nil,
        commitCount: Int? = nil
    ) {
        self.preview = preview
        self.viewer = viewer
        self.files = files
        self.timeline = timeline
        self.projectStatuses = projectStatuses
        self.mergeMethods = mergeMethods
        self.mergeState = mergeState
        self.pendingReviewID = pendingReviewID
        self.commitCount = commitCount
    }
}

public enum ItemPageQuery {
    private static let events = """
    ... on IssueComment { author { login } body createdAt }
    ... on ClosedEvent { actor { login } createdAt }
    ... on ReopenedEvent { actor { login } createdAt }
    ... on LabeledEvent { actor { login } createdAt label { name } }
    ... on UnlabeledEvent { actor { login } createdAt label { name } }
    ... on AssignedEvent { actor { login } createdAt assignee { ... on User { login } } }
    ... on RenamedTitleEvent { actor { login } createdAt previousTitle currentTitle }
    ... on CrossReferencedEvent { actor { login } createdAt source { __typename ... on Issue { number } ... on PullRequest { number } } }
    """

    private static let projects = """
    projectItems(first: 5) { nodes { project { title } fieldValueByName(name: "Status") { ... on ProjectV2ItemFieldSingleSelectValue { name } } } }
    """

    private static let pullRequestFields = """
    id mergeStateStatus
    commitCount: commits { totalCount }
    files(first: 100) { nodes { path additions deletions changeType } }
    pendingReviews: reviews(first: 20, states: [PENDING]) { nodes { id viewerDidAuthor } }
    timelineItems(last: 100) {
      nodes {
        __typename
        \(events)
        ... on PullRequestReview { author { login } state body createdAt }
        ... on PullRequestCommit { commit { abbreviatedOid messageHeadline committedDate author { user { login } } } }
        ... on MergedEvent { actor { login } createdAt }
        ... on ReadyForReviewEvent { actor { login } createdAt }
        ... on ConvertToDraftEvent { actor { login } createdAt }
        ... on ReviewRequestedEvent { actor { login } createdAt requestedReviewer { ... on User { login } ... on Team { name } } }
        ... on HeadRefForcePushedEvent { actor { login } createdAt }
      }
    }
    """

    private static let issueFields = """
    timelineItems(last: 100) { nodes { __typename \(events) } }
    """

    public static func arguments(repository: String, number: Int, includesProjects: Bool) -> [String]? {
        let parts = repository.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ $0.wholeMatch(of: /[A-Za-z0-9_.-]+/) != nil }) else { return nil }

        let extra = includesProjects ? projects : ""
        let query = ItemPreviewQuery.query(
            root: "viewer { login }",
            repository: "mergeCommitAllowed squashMergeAllowed rebaseMergeAllowed",
            pullRequest: pullRequestFields + extra,
            issue: issueFields + extra
        )
        return ["api", "graphql", "-f", "query=\(query)", "-f", "owner=\(parts[0])", "-f", "name=\(parts[1])", "-F", "number=\(number)"]
    }

    private struct Response: Decodable {
        struct Payload: Decodable {
            let viewer: Person?
            let repository: Repository?
        }

        struct Repository: Decodable {
            let mergeCommitAllowed: Bool?
            let squashMergeAllowed: Bool?
            let rebaseMergeAllowed: Bool?
            let issueOrPullRequest: Node?
        }

        let data: Payload?
    }

    private struct Person: Decodable {
        let login: String?
        let name: String?
    }

    private struct Connection<Element: Decodable>: Decodable {
        let nodes: [Element?]?

        var values: [Element] { nodes?.compactMap(\.self) ?? [] }
    }

    private struct Node: Decodable {
        struct File: Decodable {
            let path: String
            let additions: Int
            let deletions: Int
            let changeType: String
        }

        struct Pending: Decodable {
            let id: String
            let viewerDidAuthor: Bool?
        }

        struct Count: Decodable {
            let totalCount: Int
        }

        struct ProjectItem: Decodable {
            struct Project: Decodable {
                let title: String
            }

            struct Value: Decodable {
                let name: String?
            }

            let project: Project?
            let fieldValueByName: Value?
        }

        let mergeStateStatus: String?
        let commitCount: Count?
        let files: Connection<File>?
        let pendingReviews: Connection<Pending>?
        let timelineItems: Connection<Event>?
        let projectItems: Connection<ProjectItem>?
    }

    private struct Event: Decodable {
        struct Commit: Decodable {
            struct Author: Decodable {
                let user: Person?
            }

            let abbreviatedOid: String?
            let messageHeadline: String?
            let committedDate: Date?
            let author: Author?
        }

        struct Source: Decodable {
            let typeName: String?
            let number: Int?

            private enum CodingKeys: String, CodingKey {
                case typeName = "__typename"
                case number
            }
        }

        struct Label: Decodable {
            let name: String
        }

        private enum CodingKeys: String, CodingKey {
            case typeName = "__typename"
            case actor, author, createdAt, body, state, commit, label, assignee, requestedReviewer, previousTitle, currentTitle, source
        }

        let typeName: String?
        let actor: Person?
        let author: Person?
        let createdAt: Date?
        let body: String?
        let state: String?
        let commit: Commit?
        let label: Label?
        let assignee: Person?
        let requestedReviewer: Person?
        let previousTitle: String?
        let currentTitle: String?
        let source: Source?

        func entry(id: Int) -> ItemPage.TimelineEntry? {
            let login = actor?.login ?? author?.login
            func event(_ text: String) -> ItemPage.TimelineEntry { .init(id: id, author: login, date: createdAt, kind: .event(text)) }
            switch typeName {
            case "IssueComment": return .init(id: id, author: login, date: createdAt, kind: .comment(body: body ?? ""))

            case "PullRequestReview": return .init(id: id, author: login, date: createdAt, kind: .review(state: state.flatMap(ItemPreview.Reviewer.State.init(rawValue:)), body: body ?? ""))

            case "PullRequestCommit":
                guard let commit, let sha = commit.abbreviatedOid else { return nil }

                return .init(id: id, author: commit.author?.user?.login, date: commit.committedDate, kind: .commit(sha: sha, headline: commit.messageHeadline ?? ""))

            case "ClosedEvent": return event("closed this")

            case "ReopenedEvent": return event("reopened this")

            case "MergedEvent": return event("merged this")

            case "ReadyForReviewEvent": return event("marked this ready for review")

            case "ConvertToDraftEvent": return event("converted this to a draft")

            case "HeadRefForcePushedEvent": return event("force-pushed the branch")

            case "LabeledEvent": return label.map { event("added the label \($0.name)") }

            case "UnlabeledEvent": return label.map { event("removed the label \($0.name)") }

            case "AssignedEvent": return assignee?.login.map { event("assigned \($0)") }

            case "ReviewRequestedEvent": return (requestedReviewer?.login ?? requestedReviewer?.name).map { event("requested a review from \($0)") }

            case "RenamedTitleEvent": return previousTitle.flatMap { old in currentTitle.map { event("renamed this from \(old) to \($0)") } }

            case "CrossReferencedEvent": return source?.number.map { event("mentioned this in #\($0)") }

            default: return nil
            }
        }
    }

    public static func parse(_ output: Data) -> ItemPage? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let preview = ItemPreviewQuery.parse(output), let payload = (try? decoder.decode(Response.self, from: output))?.data,
              let node = payload.repository?.issueOrPullRequest
        else { return nil }

        let repository = payload.repository
        let methods: [(ItemPage.MergeMethod, Bool?)] = [(.squash, repository?.squashMergeAllowed), (.merge, repository?.mergeCommitAllowed), (.rebase, repository?.rebaseMergeAllowed)]
        let timeline = (node.timelineItems?.values ?? []).enumerated().compactMap { $1.entry(id: $0) }
        return ItemPage(
            preview: preview,
            viewer: payload.viewer?.login,
            files: (node.files?.values ?? []).map { .init(path: $0.path, additions: $0.additions, deletions: $0.deletions, changeType: $0.changeType) },
            timeline: timeline,
            projectStatuses: (node.projectItems?.values ?? []).compactMap { item in item.project.map { .init(project: $0.title, status: item.fieldValueByName?.name) } },
            mergeMethods: methods.filter { $0.1 == true }.map(\.0),
            mergeState: .init(node.mergeStateStatus),
            pendingReviewID: node.pendingReviews?.values.first { $0.viewerDidAuthor == true }?.id,
            commitCount: node.commitCount?.totalCount
        )
    }
}

public enum ItemAction {
    public enum ReviewEvent: String, Sendable {
        case approve = "APPROVE"
        case requestChanges = "REQUEST_CHANGES"
        case comment = "COMMENT"

        var flag: String {
            switch self {
            case .approve: "--approve"
            case .requestChanges: "--request-changes"
            case .comment: "--comment"
            }
        }
    }

    public static func comment(repository: String, number: Int, isPullRequest: Bool, body: String) -> [String] {
        [isPullRequest ? "pr" : "issue", "comment", String(number), "--repo", repository, "--body=\(body)"]
    }

    public static func review(repository: String, number: Int, event: ReviewEvent, body: String) -> [String] {
        ["pr", "review", String(number), "--repo", repository, event.flag, "--body=\(body)"]
    }

    public static func submitPendingReview(reviewID: String, event: ReviewEvent, body: String) -> [String] {
        let query = "mutation($id: ID!, $event: PullRequestReviewEvent!, $body: String) { submitPullRequestReview(input: {pullRequestReviewId: $id, event: $event, body: $body}) { pullRequestReview { id } } }"
        return ["api", "graphql", "-f", "query=\(query)", "-f", "id=\(reviewID)", "-f", "event=\(event.rawValue)", "-f", "body=\(body)"]
    }

    public static func merge(repository: String, number: Int, method: ItemPage.MergeMethod) -> [String] {
        ["pr", "merge", String(number), "--repo", repository, "--\(method.rawValue)"]
    }

    public static func setIssueOpen(repository: String, number: Int, isOpen: Bool) -> [String] {
        isOpen ? ["issue", "reopen", String(number), "--repo", repository] : ["issue", "close", String(number), "--repo", repository]
    }
}
