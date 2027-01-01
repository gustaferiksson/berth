import BerthCore
import Foundation
import Synchronization

nonisolated struct PullRequest: Sendable, Hashable, Codable {
    let number: Int
    let url: URL
    let title: String
    let state: PullRequestState
    var baseRefName: String?
    var headRefName: String?
    var headRefOid: String?
    var checks: PullRequestChecks.State?
    var closingIssues: [ClosingIssue] = []
    var reviewDecision: InboxPullRequest.ReviewDecision?
    var closedAt: Date?
    var commentCount = 0
    var additions: Int?
    var deletions: Int?

    var link: PullRequestLink? { PullRequestLink.parse(url.absoluteString) }
}

nonisolated enum IssueState: Sendable, Codable {
    case open
    case completed
    case notPlanned
}

nonisolated struct ClosingIssue: Sendable, Hashable, Codable {
    let ref: IssueRef
    let title: String
    var state: IssueState?
}

nonisolated struct SessionPullRequest: PullRequestCandidate, Hashable {
    let repository: String
    let pullRequest: PullRequest
    let head: String?

    var number: Int { pullRequest.number }
    var state: PullRequestState { pullRequest.state }
}

nonisolated struct ItemActionFailure: Error, Sendable {
    let message: String
}

nonisolated struct PullRequestBranch: Sendable, Hashable {
    let repository: String
    let branch: String
}

nonisolated struct ReviewPullRequestStackKey: Hashable, Sendable {
    let repository: String
    let head: String
    let base: String
}

nonisolated struct ReviewPullRequestStack: Sendable {
    let parent: PullRequest?
    let children: [PullRequest]
}

nonisolated enum PullRequestStatus {
    private static let gh: String? = {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["BERTH_GH"], FileManager.default.isExecutableFile(atPath: path) { return path }

        #endif
        let paths = [sessionShellPath(), "/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"].compactMap(\.self)
        return paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    /// The gh that sessions find. Berth's own PATH lacks Homebrew and the user's folders.
    private static func sessionShellPath() -> String? {
        let process = Process()
        let pipe = Pipe()
        let finished = DispatchSemaphore(value: 0)
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = ["-ilc", "whence -p gh || echo"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in finished.signal() }
        guard (try? process.run()) != nil else { return nil }
        guard finished.wait(timeout: .now() + 10) == .success else {
            // An interactive zsh ignores SIGTERM.
            kill(process.processIdentifier, SIGKILL)
            return nil
        }

        // Something the profile started may keep the pipe open, so this can't wait for its end.
        return String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self).split(whereSeparator: \.isNewline).last.map(String.init)
    }

    enum ProjectFailure: Error {
        case noCLI, needsScope, failed
    }

    static let worktrunk = ["/opt/homebrew/bin/wt", "/usr/local/bin/wt", NSHomeDirectory() + "/.cargo/bin/wt", NSHomeDirectory() + "/.local/bin/wt"].first { FileManager.default.isExecutableFile(atPath: $0) }

    static func head(of link: PullRequestLink) -> PullRequestHead? {
        guard let gh, let output = run(gh, arguments: PullRequestCheckout.viewArguments(repository: link.repository, number: link.number), requireSuccess: true) else { return nil }

        return PullRequestCheckout.parseHead(output)
    }

    static func trust(of link: PullRequestLink) -> PullRequestTrust? {
        guard let gh,
              let pullRequest = run(gh, arguments: PullRequestTrust.arguments(repository: link.repository, number: link.number), requireSuccess: true),
              let viewer = run(gh, arguments: ["api", "user", "--jq", ".login"], requireSuccess: true)
        else { return nil }

        return PullRequestTrust(pullRequest: pullRequest, viewer: viewer)
    }

    private struct Response: Decodable {
        struct Payload: Decodable {
            let info: Info?
            let branches: [String: Connection?]?
            let numbers: [String: Node?]?
        }

        struct Info: Decodable {
            struct Ref: Decodable {
                let name: String
            }

            let nameWithOwner: String
            let defaultBranchRef: Ref?
        }

        struct Connection: Decodable {
            let nodes: [Node]
        }

        struct Node: Decodable {
            struct Repository: Decodable {
                let nameWithOwner: String
            }

            struct Rollup: Decodable {
                let state: String
            }

            struct Issue: Decodable {
                let number: Int
                let title: String
                let state: String?
                let stateReason: String?
                let repository: Repository
            }

            struct Closing: Decodable {
                let nodes: [Issue]
            }

            struct Comments: Decodable {
                let totalCount: Int
            }

            let number: Int
            let url: URL
            let title: String
            let state: String
            let isDraft: Bool
            let baseRefName: String?
            let headRefName: String?
            let headRefOid: String?
            let headRepository: Repository?
            let statusCheckRollup: Rollup?
            let reviewDecision: String?
            let closedAt: String?
            let closingIssuesReferences: Closing?
            let comments: Comments?
            let additions: Int?
            let deletions: Int?
        }

        let data: Payload?
    }

    private static let batchSize = 8

    @concurrent static func fetch(_ branches: Set<PullRequestBranch>, linked: Set<PullRequestLink>) async -> (branches: [PullRequestBranch: PullRequest?], linked: [PullRequestLink: PullRequest]) {
        guard let gh else { return ([:], [:]) }

        let repositories = Set(branches.map(\.repository) + linked.map(\.repository)).sorted()
        let owners = Dictionary(grouping: repositories) { $0.split(separator: "/").first.map { $0.lowercased() } ?? "" }
        let batches = owners.values.flatMap { names in stride(from: 0, to: names.count, by: batchSize).map { Array(names[$0..<min($0 + batchSize, names.count)]) } }
        return await withTaskGroup(of: (branches: [PullRequestBranch: PullRequest?], linked: [PullRequestLink: PullRequest]).self) { group in
            for batch in batches {
                let requests = batch.map { repository in
                    (repository: repository, branches: branches.filter { $0.repository == repository }.map(\.branch), numbers: linked.filter { $0.repository == repository }.map(\.number))
                }
                group.addTask { fetch(requests, gh: gh) }
            }
            return await group.reduce(into: ([:], [:])) { results, fetched in
                results.branches.merge(fetched.branches) { $1 }
                results.linked.merge(fetched.linked) { $1 }
            }
        }
    }

    private static let nodeFields = "number url title state isDraft baseRefName headRefName headRefOid headRepository { nameWithOwner } statusCheckRollup { state } reviewDecision closedAt comments { totalCount } additions deletions closingIssuesReferences(first: 5) { nodes { number title state stateReason repository { nameWithOwner } } }"

    static func stack(_ key: ReviewPullRequestStackKey) -> ReviewPullRequestStack? {
        let parts = key.repository.split(separator: "/", omittingEmptySubsequences: false)
        guard let gh, parts.count == 2 else { return nil }

        let query = """
        query($owner: String!, $name: String!, $head: String!, $base: String!) {
          info: repository(owner: $owner, name: $name) { nameWithOwner defaultBranchRef { name } }
          branches: repository(owner: $owner, name: $name) {
            parent: pullRequests(headRefName: $base, states: [OPEN], first: 10, orderBy: {field: UPDATED_AT, direction: DESC}) { nodes { \(nodeFields) } }
            children: pullRequests(baseRefName: $head, states: [OPEN], first: 100) { nodes { \(nodeFields) } }
          }
        }
        """
        let arguments = ["api", "graphql", "-f", "query=\(query)", "-f", "owner=\(parts[0])", "-f", "name=\(parts[1])", "-f", "head=\(key.head)", "-f", "base=\(key.base)"]
        guard let output = run(gh, arguments: arguments, requireSuccess: true),
              let payload = (try? JSONDecoder().decode(Response.self, from: output))?.data,
              let info = payload.info, let branches = payload.branches
        else { return nil }

        let parent = key.base == info.defaultBranchRef?.name ? nil : (branches["parent"] ?? nil)?.nodes.first { $0.headRepository?.nameWithOwner == info.nameWithOwner }
        return ReviewPullRequestStack(parent: parent.map(pullRequest), children: (branches["children"] ?? nil)?.nodes.map(pullRequest) ?? [])
    }

    private struct AnyKey: CodingKey {
        let stringValue: String
        let intValue: Int? = nil

        init(_ value: String) { stringValue = value }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue _: Int) { nil }
    }

    private struct Batch: Decodable {
        struct Repository: Decodable {
            let nameWithOwner: String
            let defaultBranch: String?
            let branches: [String: [Response.Node]]
            let numbers: [String: Response.Node?]

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: AnyKey.self)
                nameWithOwner = try container.decode(String.self, forKey: AnyKey("nameWithOwner"))
                defaultBranch = try container.decodeIfPresent(Response.Info.Ref.self, forKey: AnyKey("defaultBranchRef"))?.name
                var branches: [String: [Response.Node]] = [:]
                var numbers: [String: Response.Node?] = [:]
                for key in container.allKeys where key.stringValue.dropFirst().allSatisfy(\.isNumber) && key.stringValue.count > 1 {
                    if key.stringValue.hasPrefix("b") {
                        branches[key.stringValue] = try container.decode(Response.Connection.self, forKey: key).nodes
                    } else if key.stringValue.hasPrefix("n") {
                        numbers[key.stringValue] = try container.decode(Response.Node?.self, forKey: key)
                    }
                }
                self.branches = branches
                self.numbers = numbers
            }
        }

        let data: [String: Repository?]?
    }

    private static func fetch(_ requests: [(repository: String, branches: [String], numbers: [Int])], gh: String) -> (branches: [PullRequestBranch: PullRequest?], linked: [PullRequestLink: PullRequest]) {
        let valid = requests.filter { request in
            let parts = request.repository.split(separator: "/").map(String.init)
            return parts.count == 2 && parts.allSatisfy { $0.wholeMatch(of: /[A-Za-z0-9_.-]+/) != nil }
        }
        guard !valid.isEmpty else { return ([:], [:]) }

        let variables = valid.enumerated().flatMap { index, request in
            request.branches.indices.map { "$r\(index)b\($0): String!" } + request.numbers.indices.map { "$r\(index)n\($0): Int!" }
        }.joined(separator: ", ")
        let fields = valid.enumerated().map { index, request in
            let parts = request.repository.split(separator: "/")
            let branchFields = request.branches.indices.map { "b\($0): pullRequests(headRefName: $r\(index)b\($0), first: 10, orderBy: {field: UPDATED_AT, direction: DESC}) { nodes { \(nodeFields) } }" }
            let numberFields = request.numbers.indices.map { "n\($0): pullRequest(number: $r\(index)n\($0)) { \(nodeFields) }" }
            return "r\(index): repository(owner: \"\(parts[0])\", name: \"\(parts[1])\") { nameWithOwner defaultBranchRef { name } \((branchFields + numberFields).joined(separator: " ")) }"
        }.joined(separator: " ")
        let query = "query\(variables.isEmpty ? "" : "(\(variables))") { \(fields) }"
        let arguments = ["api", "graphql", "-f", "query=\(query)"] + valid.enumerated().flatMap { index, request in
            request.branches.enumerated().flatMap { ["-f", "r\(index)b\($0.offset)=\($0.element)"] } + request.numbers.enumerated().flatMap { ["-F", "r\(index)n\($0.offset)=\($0.element)"] }
        }
        guard let output = run(gh, arguments: arguments), let payload = (try? JSONDecoder().decode(Batch.self, from: output))?.data else { return ([:], [:]) }

        var found: [PullRequestBranch: PullRequest?] = [:]
        var linked: [PullRequestLink: PullRequest] = [:]
        for (index, request) in valid.enumerated() {
            guard let info = payload["r\(index)"] ?? nil else { continue }

            for (offset, branch) in request.branches.enumerated() {
                guard let nodes = info.branches["b\(offset)"] else { continue }

                let own = nodes.filter { $0.headRepository?.nameWithOwner == info.nameWithOwner }
                let node = branch == info.defaultBranch ? nil : own.first { $0.state == "OPEN" } ?? own.first
                found[PullRequestBranch(repository: request.repository, branch: branch)] = .some(node.map(pullRequest))
            }
            for (offset, number) in request.numbers.enumerated() {
                guard let node = info.numbers["n\(offset)"] ?? nil else { continue }

                linked[PullRequestLink(repository: request.repository, number: number)] = pullRequest(node)
            }
        }
        return (found, linked)
    }

    private static func pullRequest(_ node: Response.Node) -> PullRequest {
        let state: PullRequestState = node.state == "MERGED" ? .merged : node.state == "CLOSED" ? .closed : node.isDraft ? .draft : .open
        return PullRequest(number: node.number, url: node.url, title: node.title, state: state, baseRefName: node.baseRefName, headRefName: node.headRefName, headRefOid: node.headRefOid, checks: node.statusCheckRollup.map { PullRequestChecks.State($0.state) }, closingIssues: node.closingIssuesReferences?.nodes.map { ClosingIssue(ref: IssueRef(repository: $0.repository.nameWithOwner, number: $0.number), title: $0.title, state: IssueState(state: $0.state, reason: $0.stateReason)) } ?? [], reviewDecision: node.reviewDecision.flatMap(InboxPullRequest.ReviewDecision.init(rawValue:)), closedAt: node.closedAt.flatMap { try? Date.ISO8601FormatStyle().parse($0) }, commentCount: node.comments?.totalCount ?? 0, additions: node.additions, deletions: node.deletions)
    }

    static func inbox() -> [InboxPullRequest]? {
        guard let gh, let output = run(gh, arguments: PullRequestInbox.arguments) else { return nil }

        return PullRequestInbox.parse(output)
    }

    static func issueInbox() -> [InboxIssue]? {
        guard let gh, let output = run(gh, arguments: IssueInbox.arguments, requireSuccess: true) else { return nil }

        return IssueInbox.parse(output)
    }

    static func itemList(_ query: ItemListQuery, after cursor: String? = nil) -> ItemListPage? {
        guard let gh, let output = run(gh, arguments: ItemList.arguments(for: query, after: cursor), requireSuccess: true) else { return nil }

        return ItemList.parse(output, kind: query.scope.kind)
    }

    static func itemCounts(_ scopes: [ItemListScope]) -> [ItemListScope: ItemListCounts]? {
        guard let gh, let output = run(gh, arguments: ItemList.countArguments(for: scopes), requireSuccess: true) else { return nil }

        return ItemList.parseCounts(output, scopes: scopes)
    }

    static func projectList() -> Result<ProjectList, ProjectFailure> {
        projectQuery(ProjectQueries.listArguments, parse: ProjectQueries.parseList)
    }

    static func moveProjectItem(_ arguments: [String]) -> ProjectFailure? {
        guard case let .failure(failure) = projectQuery(arguments, parse: { _, _ in Result<Void, ProjectQueries.Failure>.success(()) }) else { return nil }

        return failure
    }

    static func projectBoard(_ project: ProjectRef) -> Result<ProjectBoard, ProjectFailure> {
        var pages: [ProjectQueries.BoardPage] = []
        var cursor: String?
        var seenCursors: Set<String> = []
        var itemCount = 0
        // swiftlint:disable:next polling_loop - pages through one GraphQL query and ends at the last page, no timer
        while !Task.isCancelled {
            let arguments = ProjectQueries.boardArguments(projectID: project.id, cursor: cursor)
            switch projectQuery(arguments, parse: { ProjectQueries.parseBoardPage($0, projectID: project.id, stderr: $1) }) {
            case let .failure(error): return .failure(error)
            case let .success(page):
                pages.append(page)
                itemCount += page.items.count
                if !page.hasNextPage || itemCount >= ProjectQueries.itemLimit {
                    return .success(ProjectQueries.mergePages(project: project, pages: pages))
                }
                guard let endCursor = page.endCursor, seenCursors.insert(endCursor).inserted else { return .failure(.failed) }

                cursor = endCursor
            }
        }
        return .failure(.failed)
    }

    private static func projectQuery<Payload>(_ arguments: [String], parse: (Data, String) -> Result<Payload, ProjectQueries.Failure>) -> Result<Payload, ProjectFailure> {
        guard let gh else { return .failure(.noCLI) }
        guard let result = runProcess(gh, arguments: arguments, capturesStderr: true) else { return .failure(.failed) }

        let stderr = String(decoding: result.stderr, as: UTF8.self)
        guard result.succeeded else {
            return .failure(ProjectQueries.failure(result.stdout, stderr: stderr) == .missingScope ? .needsScope : .failed)
        }

        return parse(result.stdout, stderr).mapError { $0 == .missingScope ? .needsScope : .failed }
    }

    static func linkedPullRequests(issue: IssueReference) -> Result<[LinkedPullRequest], IssuePullRequests.LookupError> {
        issueTimeline(issue: issue).map { $0.filter(\.isOpen) }
    }

    static func issueTimeline(issue: IssueReference) -> Result<[LinkedPullRequest], IssuePullRequests.LookupError> {
        guard let gh else { return .failure(.missingCLI) }
        guard let output = run(gh, arguments: IssuePullRequests.arguments(issue: issue)) else { return .failure(.requestFailed) }

        return IssuePullRequests.parse(output)
    }

    static func detail(repository: String, number: Int) -> PullRequestDetail? {
        guard let gh, let arguments = PullRequestDetail.arguments(repository: repository, number: number), let output = run(gh, arguments: arguments) else { return nil }

        return PullRequestDetail.parse(output)
    }

    static func ownReview(repository: String, number: Int) -> PullRequestOwnReview? {
        guard let gh, let arguments = PullRequestOwnReview.arguments(repository: repository, number: number), let output = run(gh, arguments: arguments) else { return nil }

        return PullRequestOwnReview.parse(output)
    }

    static func preview(repository: String, number: Int) -> ItemPreview? {
        guard let gh, let arguments = ItemPreviewQuery.arguments(repository: repository, number: number),
              let output = run(gh, arguments: arguments, requireSuccess: true)
        else { return nil }

        return ItemPreviewQuery.parse(output)
    }

    static func page(repository: String, number: Int, includesProjects: Bool) -> ItemPage? {
        guard let gh, let arguments = ItemPageQuery.arguments(repository: repository, number: number, includesProjects: includesProjects),
              let output = run(gh, arguments: arguments, requireSuccess: true)
        else { return nil }

        return ItemPageQuery.parse(output)
    }

    static func perform(_ arguments: [String]) -> Result<Void, ItemActionFailure> {
        guard let gh else { return .failure(.init(message: "GitHub CLI (gh) is unavailable")) }
        guard let result = runProcess(gh, arguments: arguments, capturesStderr: true) else { return .failure(.init(message: "Couldn’t run the GitHub CLI (gh)")) }
        guard result.succeeded else {
            let message = String(decoding: result.stderr, as: UTF8.self).split(separator: "\n").first.map(String.init) ?? "The GitHub CLI (gh) failed"
            return .failure(.init(message: message))
        }

        return .success(())
    }

    static func reply(repository: String, threadID: String, body: String) -> Bool {
        guard let gh, let target = reviewTarget(gh, nodeID: threadID, repository: repository) else { return false }

        let reviewID: String
        if let pending = target.pendingReviewID {
            reviewID = pending
        } else {
            let query = "mutation($id: ID!) { addPullRequestReview(input: {pullRequestId: $id}) { pullRequestReview { id state } } }"
            let result = reviewData(gh, arguments: ["api", "graphql", "-f", "query=\(query)", "-f", "id=\(target.pullRequestID)"])?["addPullRequestReview"] as? NSDictionary
            guard let review = result?["pullRequestReview"] as? NSDictionary,
                  review["state"] as? String == "PENDING",
                  let id = review["id"] as? String
            else { return false }

            reviewID = id
        }

        let arguments = ReviewThread.replyArguments(threadID: threadID, body: body) + ["-f", "reviewID=\(reviewID)"]
        let result = reviewData(gh, arguments: arguments)?["addPullRequestReviewThreadReply"] as? NSDictionary
        return (result?["comment"] as? NSDictionary)?["id"] is String
    }

    static func addThread(pullRequestID: String, comment: ReviewComment) -> Bool {
        guard let gh, let target = reviewTarget(gh, nodeID: pullRequestID) else { return false }

        let arguments = ReviewThread.newThreadArguments(pullRequestID: pullRequestID, comment: comment) + (target.pendingReviewID.map { ["-f", "reviewID=\($0)"] } ?? [])
        let result = reviewData(gh, arguments: arguments)?["addPullRequestReviewThread"] as? NSDictionary
        return (result?["thread"] as? NSDictionary)?["id"] is String
    }

    private static func reviewTarget(_ gh: String, nodeID: String, repository: String? = nil) -> (pullRequestID: String, pendingReviewID: String?)? {
        let query = "query($id: ID!) { node(id: $id) { ...ReviewTarget ... on PullRequestReviewThread { pullRequest { ...ReviewTarget } } } } fragment ReviewTarget on PullRequest { id repository { nameWithOwner } reviews(first: 100, states: [PENDING]) { nodes { id viewerDidAuthor } } }"
        guard let node = reviewData(gh, arguments: ["api", "graphql", "-f", "query=\(query)", "-f", "id=\(nodeID)"])?["node"] as? NSDictionary else { return nil }

        let pullRequest = node["pullRequest"] as? NSDictionary ?? node
        guard let pullRequestID = pullRequest["id"] as? String,
              let name = (pullRequest["repository"] as? NSDictionary)?["nameWithOwner"] as? String,
              repository == nil || name.lowercased() == repository?.lowercased()
        else { return nil }

        let reviews = ((pullRequest["reviews"] as? NSDictionary)?["nodes"] as? NSArray)?.compactMap { $0 as? NSDictionary }
        return (pullRequestID, reviews?.first(where: { $0["viewerDidAuthor"] as? Bool == true })?["id"] as? String)
    }

    private static func reviewData(_ gh: String, arguments: [String]) -> NSDictionary? {
        guard let output = run(gh, arguments: arguments, requireSuccess: true),
              let response = (try? JSONSerialization.jsonObject(with: output)) as? NSDictionary,
              response["errors"] == nil
        else { return nil }

        return response["data"] as? NSDictionary
    }

    private static func run(_ executable: String, arguments: [String], requireSuccess: Bool = false) -> Data? {
        guard let result = runProcess(executable, arguments: arguments, capturesStderr: false), !requireSuccess || result.succeeded else { return nil }

        return result.stdout
    }

    private static func runProcess(_ executable: String, arguments: [String], capturesStderr: Bool) -> (stdout: Data, stderr: Data, succeeded: Bool)? {
        let process = Process()
        let pipe = Pipe()
        let stderr = capturesStderr ? Pipe() : nil
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = stderr ?? FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }

        let output: (stdout: Data, stderr: Data)
        if let stderr {
            let streams = [pipe.fileHandleForReading, stderr.fileHandleForReading]
            let captured = Mutex([Data(), Data()])
            DispatchQueue.concurrentPerform(iterations: streams.count) { index in
                let data = streams[index].readDataToEndOfFile()
                captured.withLock { $0[index] = data }
            }
            output = captured.withLock { ($0[0], $0[1]) }
        } else {
            output = (pipe.fileHandleForReading.readDataToEndOfFile(), Data())
        }
        assertingOffMain { process.waitUntilExit() }
        return (output.stdout, output.stderr, process.terminationStatus == 0)
    }
}

extension IssueState {
    nonisolated init?(state: String?, reason: String?) {
        if state == "OPEN" { self = .open } else if state == "CLOSED" { self = reason == "COMPLETED" ? .completed : .notPlanned } else { return nil }
    }
}
