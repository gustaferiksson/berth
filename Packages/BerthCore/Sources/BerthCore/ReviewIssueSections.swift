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

    public struct Group: Hashable, Sendable {
        public let issue: IssueRef?
        public let pullRequests: [PullRequestLink]
    }

    public static func groups(issues: [IssueRef], pullRequests: [Entry]) -> [Group] {
        let grouped = unique(issues + pullRequests.flatMap(\.closes)).compactMap { issue -> Group? in
            let links = unique(pullRequests.filter { $0.closes.contains(issue) }.map(\.link))
            return links.isEmpty ? nil : Group(issue: issue, pullRequests: links)
        }
        let loose = unique(pullRequests.filter(\.closes.isEmpty).map(\.link))
        return grouped + (loose.isEmpty ? [] : [Group(issue: nil, pullRequests: loose)])
    }

    private static func unique<Element: Hashable>(_ elements: [Element]) -> [Element] {
        var seen: Set<Element> = []
        return elements.filter { seen.insert($0).inserted }
    }
}
