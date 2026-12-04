import Foundation

public enum ReviewIssueSections {
    public struct Entry: Hashable, Sendable {
        public let link: PullRequestLink
        public let closes: [IssueRef]

        public init(link: PullRequestLink, closes: [IssueRef]) {
            self.link = link
            self.closes = closes
        }
    }

    public struct Repository: Hashable, Sendable {
        public let id: String
        public let pullRequests: [Entry]

        public init(id: String, pullRequests: [Entry]) {
            self.id = id
            self.pullRequests = pullRequests
        }
    }

    public struct Member: Hashable, Sendable {
        public let id: String
        public let issues: Set<IssueRef>

        public init(id: String, issues: Set<IssueRef>) {
            self.id = id
            self.issues = issues
        }
    }

    public struct Row: Hashable, Sendable, Identifiable {
        public let id: String
        public let pullRequests: [PullRequestLink]
    }

    public struct Section: Hashable, Sendable, Identifiable {
        public let issue: IssueRef
        public let rows: [Row]
        public let sessionIDs: [String]

        public var id: String { issue.key }
        public var pullRequestCount: Int { Set(rows.flatMap(\.pullRequests)).count }
        public var repositoryCount: Int { rows.count }
    }

    public struct Layout: Hashable, Sendable {
        public let sections: [Section]
        public let withoutPullRequests: [IssueRef]
        public let loose: [Row]
    }

    public static func combinedChecks(_ states: [PullRequestChecks.State?]) -> PullRequestChecks.State? {
        let known = states.compactMap(\.self)
        if known.contains(.failed) { return .failed }
        if known.contains(.running) { return .running }

        return known.isEmpty ? nil : .passed
    }

    public struct Group: Hashable, Sendable {
        public let issue: IssueRef?
        public let pullRequests: [PullRequestLink]
    }

    public static func layout(issues: [IssueRef], repositories: [Repository], members: [Member]) -> Layout {
        let universe = ordered(issues, adding: repositories.flatMap(\.pullRequests))
        let sections = universe.compactMap { issue -> Section? in
            let rows = repositories.compactMap { repository -> Row? in
                let links = unique(repository.pullRequests.filter { $0.closes.contains(issue) }.map(\.link))
                return links.isEmpty ? nil : Row(id: repository.id, pullRequests: links)
            }
            guard !rows.isEmpty else { return nil }

            return Section(issue: issue, rows: rows, sessionIDs: members.filter { $0.issues.contains(issue) }.map(\.id))
        }
        let withPullRequests = Set(sections.map(\.issue))
        let loose = repositories.filter { repository in repository.pullRequests.allSatisfy(\.closes.isEmpty) }
            .map { Row(id: $0.id, pullRequests: unique($0.pullRequests.map(\.link))) }
        return Layout(sections: sections, withoutPullRequests: universe.filter { !withPullRequests.contains($0) }, loose: loose)
    }

    public static func groups(issues: [IssueRef], pullRequests: [Entry]) -> [Group] {
        let grouped = ordered(issues, adding: pullRequests).compactMap { issue -> Group? in
            let links = unique(pullRequests.filter { $0.closes.contains(issue) }.map(\.link))
            return links.isEmpty ? nil : Group(issue: issue, pullRequests: links)
        }
        let loose = unique(pullRequests.filter(\.closes.isEmpty).map(\.link))
        return grouped + (loose.isEmpty ? [] : [Group(issue: nil, pullRequests: loose)])
    }

    private static func ordered(_ issues: [IssueRef], adding entries: [Entry]) -> [IssueRef] {
        unique(issues + entries.flatMap(\.closes))
    }

    private static func unique<Element: Hashable>(_ elements: [Element]) -> [Element] {
        var seen: Set<Element> = []
        return elements.filter { seen.insert($0).inserted }
    }
}
