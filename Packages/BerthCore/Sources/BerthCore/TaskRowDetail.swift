import Foundation

public struct TaskRowDetail: Equatable, Sendable {
    public let repository: String?
    public let agent: Agent?
    public let branch: String?

    public init(session: SessionSummary, peers: [SessionSummary], repositoryRoots: [String: String], hasPullRequest: Bool) {
        let isLoose = peers.isEmpty
        let repositories = Self.repositoryNames(of: [session] + peers, repositoryRoots: repositoryRoots)
        repository = isLoose || repositories.count > 1 ? repositories.first : nil
        agent = session.agent == .claude ? nil : session.agent
        let showsBranch = isLoose ? session.branch != "main" : Set(peers.map(\.branch)).count > 1
        branch = !hasPullRequest && showsBranch ? session.branch : nil
    }

    public static func repositoryNames(of members: [SessionSummary], repositoryRoots: [String: String]) -> [String] {
        var seen = Set<String>()
        return members.map { URL(filePath: repositoryRoots[$0.checkout] ?? $0.checkout).lastPathComponent }
            .filter { seen.insert($0).inserted }
    }
}
