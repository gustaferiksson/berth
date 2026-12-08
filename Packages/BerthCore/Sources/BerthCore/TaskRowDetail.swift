import Foundation

public struct TaskRowDetail: Equatable, Sendable {
    public let taskTitle: String?
    public let repository: String?
    public let harness: String?
    public let branch: String?

    public init(session: SessionSummary, peers: [SessionSummary], repositoryRoots: [String: String], hasPullRequest: Bool, taskTitle: String?, isInNeedsAttention: Bool) {
        let isLoose = peers.isEmpty
        let repositories = Self.repositoryNames(of: [session] + peers, repositoryRoots: repositoryRoots)
        self.taskTitle = isInNeedsAttention && !isLoose ? taskTitle : nil
        repository = isInNeedsAttention || isLoose || repositories.count > 1 ? repositories.first : nil
        harness = session.agent == .claude ? nil : session.agent.harness.name
        let showsBranch = isLoose ? session.branch != "main" : Set(peers.map(\.branch)).count > 1
        branch = !hasPullRequest && showsBranch ? session.branch : nil
    }

    public static func repositoryNames(of members: [SessionSummary], repositoryRoots: [String: String]) -> [String] {
        var seen = Set<String>()
        return members.map { URL(filePath: repositoryRoots[$0.checkout] ?? $0.checkout).lastPathComponent }
            .filter { seen.insert($0).inserted }
    }
}
