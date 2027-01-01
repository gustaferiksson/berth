import Foundation

public struct ControlProjectTask: Codable, Equatable, Sendable {
    public var key: String
    public var status: String?
    public var title: String?
    public var pullRequests: [String]?

    public init(key: String, status: String? = nil, title: String? = nil, pullRequests: [String]? = nil) {
        self.key = key
        self.status = status
        self.title = title
        self.pullRequests = pullRequests
    }
}

public struct ProjectRefusal: Error, Equatable {
    public let message: String
}

public struct FolderProject: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let folder: String
    public let agent: Agent
    public var tabID: UUID?
    public var sessions: [String]
    public private(set) var tasks: [ProjectTask] = []
    public private(set) var decisions: [String] = []
    /// The last thing the orchestrator was told about each pull request, by URL.
    public var pullRequestMarks: [String: String] = [:]

    public var name: String { URL(filePath: folder).lastPathComponent }

    public init(id: UUID = UUID(), folder: String, agent: Agent, tabID: UUID? = nil, sessions: [String] = []) {
        self.id = id
        self.folder = folder
        self.agent = agent
        self.tabID = tabID
        self.sessions = sessions
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        folder = try container.decode(String.self, forKey: .folder)
        agent = try container.decode(Agent.self, forKey: .agent)
        tabID = try container.decodeIfPresent(UUID.self, forKey: .tabID)
        sessions = try container.decode([String].self, forKey: .sessions)
        tasks = try container.decodeIfPresent([ProjectTask].self, forKey: .tasks) ?? []
        decisions = try container.decodeIfPresent([String].self, forKey: .decisions) ?? []
        pullRequestMarks = try container.decodeIfPresent([String: String].self, forKey: .pullRequestMarks) ?? [:]
    }

    public func pullRequestNews(_ status: (PullRequestLink) -> (state: PullRequestState, checks: PullRequestChecks.State?, head: String?)?) -> (news: [String], marks: [String: String]) {
        var news: [String] = []
        var marks = pullRequestMarks
        for task in tasks where task.state != .done {
            for pullRequest in task.pullRequests ?? [] {
                let url = pullRequest.url.absoluteString
                guard let link = PullRequestLink.parse(url), let (state, checks, head) = status(link) else { continue }

                let event: String? = switch (state, checks) {
                case (.merged, _): "merged"
                case (.closed, _): "closed without merging"
                case (_, .passed): "checks passed"
                case (_, .failed): "checks failed"
                default: nil
                }
                // A new commit whose checks end the same way is news too.
                let mark = event.map { "\($0) \(head ?? "")" } ?? ""
                let known = marks.updateValue(mark, forKey: url)
                let wasAlreadySettled = known == nil && [.merged, .closed].contains(state)
                if let event, mark != known, !wasAlreadySettled { news.append("\(url) (task \(task.id)): \(event)") }
            }
        }
        return (news, marks)
    }

    public mutating func updateTask(_ update: ControlProjectTask) throws(ProjectRefusal) {
        guard !update.key.isEmpty, update.key.count <= 64, !update.key.contains(where: \.isWhitespace) else {
            throw ProjectRefusal(message: "key must be 1 to 64 characters without spaces or line breaks")
        }

        let index = tasks.firstIndex { $0.id == update.key }
        let current = index.map { tasks[$0] }
        guard let state = update.status.map(ProjectTask.State.init(rawValue:)) ?? current?.state else {
            throw ProjectRefusal(message: "status must be todo, doing, blocked or done, and a new task needs one")
        }
        guard let title = update.title ?? current?.title, title.count <= 300, title.contains(where: { !$0.isWhitespace }) else {
            throw ProjectRefusal(message: "title must be 1 to 300 characters, and a new task needs one")
        }

        var pullRequests = current?.pullRequests ?? []
        for reported in update.pullRequests ?? [] {
            guard let link = PullRequestLink.parse(reported), let url = URL(string: "https://github.com/\(link.repository)/pull/\(link.number)") else {
                throw ProjectRefusal(message: "\(reported) is not a GitHub pull request URL such as https://github.com/owner/repository/pull/12")
            }

            if !pullRequests.contains(where: { PullRequestLink.parse($0.url.absoluteString) == link }) {
                pullRequests.append(RemotePullRequest(number: link.number, state: "Unknown", url: url))
            }
        }

        let task = ProjectTask(id: update.key, state: state, title: title, pullRequests: pullRequests.isEmpty ? nil : pullRequests)
        if let index { tasks[index] = task } else { tasks.append(task) }
    }

    public mutating func setQuestions(_ questions: [String]) throws(ProjectRefusal) {
        guard questions.allSatisfy({ $0.count <= 1000 && $0.contains { !$0.isWhitespace } }) else {
            throw ProjectRefusal(message: "Each question must be 1 to 1000 characters")
        }

        decisions = questions
    }
}
