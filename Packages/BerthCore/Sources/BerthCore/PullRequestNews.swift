import Foundation

public struct PullRequestNews: Equatable, Sendable {
    static let noticeCommand = "pull-request"
    private static let heading = "Pull requests of open tasks changed:"

    public let url: String
    public let event: String
    public let head: String
    public let task: String

    var mark: String { "\(event) \(head)" }
    var line: String { "\(url): \(event), commit \(head)" }

    public static func message(_ news: [Self]) -> String {
        """
        \(heading)
        \(news.map { "- \($0.line) (task \($0.task))" }.joined(separator: "\n"))

        Continue the work that waited for this. If nothing did, update the tasks and end your turn. If the same failure keeps coming back, ask the user instead of trying again.
        """
    }

    static func caption(of message: String) -> String? {
        guard message.hasPrefix(heading) else { return nil }

        return message.matches(of: /https:\/\/github\.com\/([^\s\/]+\/[^\s\/]+)\/pull\/(\d+): ([a-z ]+), commit/).map { "\($0.1)#\($0.2) \($0.3)" }.joined(separator: ", ")
    }

    func hasArrived(in entries: [RemoteEntry], since date: Date) -> Bool {
        let caption = Self.caption(of: Self.message([self]))
        return entries.contains { entry in
            entry.command == Self.noticeCommand && (entry.date ?? .distantPast) >= date && entry.text.components(separatedBy: ", ").contains { $0 == caption }
        }
    }
}
