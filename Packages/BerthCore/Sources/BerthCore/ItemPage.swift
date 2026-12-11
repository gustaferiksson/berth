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

        public enum Event: Sendable, Equatable {
            case closed, reopened, merged, labeled, unlabeled, assigned, renamed, referenced, reviewRequested, readyForReview, convertedToDraft, forcePushed
        }

        public let id: Int
        public let author: String?
        public let date: Date?
        public let kind: Kind
        public let avatarURL: URL?
        public let event: Event?
        public let label: ItemPreview.Label?
        public let reference: ItemPreview.Related?

        public init(id: Int, author: String?, date: Date?, kind: Kind, avatarURL: URL? = nil, event: Event? = nil, label: ItemPreview.Label? = nil, reference: ItemPreview.Related? = nil) {
            self.id = id
            self.author = author
            self.date = date
            self.kind = kind
            self.avatarURL = avatarURL
            self.event = event
            self.label = label
            self.reference = reference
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
    public let milestone: String?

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
        commitCount: Int? = nil,
        milestone: String? = nil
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
        self.milestone = milestone
    }
}

public enum ItemPageQuery {
    private static let events = """
    ... on IssueComment { author { login avatarUrl(size: 64) } body createdAt }
    ... on ClosedEvent { actor { login } createdAt }
    ... on ReopenedEvent { actor { login } createdAt }
    ... on LabeledEvent { actor { login } createdAt label { name color } }
    ... on UnlabeledEvent { actor { login } createdAt label { name } }
    ... on AssignedEvent { actor { login } createdAt assignee { ... on User { login } } }
    ... on RenamedTitleEvent { actor { login } createdAt previousTitle currentTitle }
    ... on CrossReferencedEvent {
      actor { login } createdAt
      source { __typename ... on Issue { number title state repository { nameWithOwner } } ... on PullRequest { number title state merged repository { nameWithOwner } } }
    }
    """

    private static let projects = """
    projectItems(first: 5) { nodes { project { title } fieldValueByName(name: "Status") { ... on ProjectV2ItemFieldSingleSelectValue { name } } } }
    """

    private static let pullRequestFields = """
    id mergeStateStatus milestone { title }
    commitCount: commits { totalCount }
    files(first: 100) { nodes { path additions deletions changeType } }
    pendingReviews: reviews(first: 20, states: [PENDING]) { nodes { id viewerDidAuthor } }
    timelineItems(last: 100) {
      nodes {
        __typename
        \(events)
        ... on PullRequestReview { author { login avatarUrl(size: 64) } state body createdAt }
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
    milestone { title }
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
        private enum CodingKeys: String, CodingKey {
            case login, name
            case avatarURL = "avatarUrl"
        }

        let login: String?
        let name: String?
        let avatarURL: URL?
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

        struct Milestone: Decodable {
            let title: String
        }

        let mergeStateStatus: String?
        let milestone: Milestone?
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
            struct Repository: Decodable {
                let nameWithOwner: String?
            }

            let typeName: String?
            let number: Int?
            let title: String?
            let state: String?
            let merged: Bool?
            let repository: Repository?

            private enum CodingKeys: String, CodingKey {
                case typeName = "__typename"
                case number, title, state, merged, repository
            }

            var related: ItemPreview.Related? {
                guard let number, let repository = repository?.nameWithOwner else { return nil }

                return .init(repository: repository, number: number, title: title ?? "", isPullRequest: typeName == "PullRequest", state: merged == true ? "MERGED" : state ?? "")
            }
        }

        struct Label: Decodable {
            let name: String
            let color: String?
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
            let shownLabel = label.map { ItemPreview.Label(name: $0.name, color: $0.color ?? "") }
            func event(_ text: String, _ event: ItemPage.TimelineEntry.Event) -> ItemPage.TimelineEntry {
                .init(id: id, author: login, date: createdAt, kind: .event(text), event: event, label: shownLabel, reference: source?.related)
            }
            switch typeName {
            case "IssueComment": return .init(id: id, author: login, date: createdAt, kind: .comment(body: body ?? ""), avatarURL: author?.avatarURL)

            case "PullRequestReview":
                return .init(id: id, author: login, date: createdAt, kind: .review(state: state.flatMap(ItemPreview.Reviewer.State.init(rawValue:)), body: body ?? ""), avatarURL: author?.avatarURL)

            case "PullRequestCommit":
                guard let commit, let sha = commit.abbreviatedOid else { return nil }

                return .init(id: id, author: commit.author?.user?.login, date: commit.committedDate, kind: .commit(sha: sha, headline: commit.messageHeadline ?? ""))

            case "ClosedEvent": return event("closed this", .closed)

            case "ReopenedEvent": return event("reopened this", .reopened)

            case "MergedEvent": return event("merged this", .merged)

            case "ReadyForReviewEvent": return event("marked this ready for review", .readyForReview)

            case "ConvertToDraftEvent": return event("converted this to a draft", .convertedToDraft)

            case "HeadRefForcePushedEvent": return event("force-pushed the branch", .forcePushed)

            case "LabeledEvent": return label.map { event("added the label \($0.name)", .labeled) }

            case "UnlabeledEvent": return label.map { event("removed the label \($0.name)", .unlabeled) }

            case "AssignedEvent": return assignee?.login.map { event("assigned \($0)", .assigned) }

            case "ReviewRequestedEvent": return (requestedReviewer?.login ?? requestedReviewer?.name).map { event("requested a review from \($0)", .reviewRequested) }

            case "RenamedTitleEvent": return previousTitle.flatMap { old in currentTitle.map { event("renamed this from \(old) to \($0)", .renamed) } }

            case "CrossReferencedEvent":
                guard let number = source?.number else { return nil }

                return event("mentioned this in \(source?.repository?.nameWithOwner ?? "")#\(number)", .referenced)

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
            commitCount: node.commitCount?.totalCount,
            milestone: node.milestone?.title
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
