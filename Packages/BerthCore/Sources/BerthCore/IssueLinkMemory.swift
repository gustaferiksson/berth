import Foundation

public struct IssueLinkMemory: Equatable, Sendable {
    private struct Stored: Codable, Equatable {
        var links: [String: [PullRequestLink]] = [:]
        var notIssues: Set<String> = []
    }

    public static let limit = 12

    private var stored: Stored

    public init(storage: String? = nil) {
        stored = storage.flatMap { try? JSONDecoder().decode(Stored.self, from: Data($0.utf8)) } ?? Stored()
    }

    public var storage: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(stored)) ?? Data("{}".utf8), as: UTF8.self)
    }

    public func links(of issue: IssueRef) -> [PullRequestLink]? {
        stored.links[issue.key]
    }

    public func isNotIssue(_ issue: IssueRef) -> Bool {
        stored.notIssues.contains(issue.key)
    }

    public mutating func record(_ result: Result<[LinkedPullRequest], IssuePullRequests.LookupError>, for issue: IssueRef) {
        switch result {
        case let .success(pullRequests):
            stored.links[issue.key] = pullRequests.prefix(Self.limit).map(\.link)
            stored.notIssues.remove(issue.key)

        case .failure(.issueNotFound), .failure(.numberIsPullRequest):
            stored.links[issue.key] = nil
            stored.notIssues.insert(issue.key)

        case .failure(.missingCLI), .failure(.requestFailed):
            break
        }
    }
}
