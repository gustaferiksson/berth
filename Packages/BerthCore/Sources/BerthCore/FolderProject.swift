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
    private struct SentNews: Codable, Equatable {
        let line: String
        let date: Date
    }

    public let id: UUID
    public let folder: String
    public let agent: Agent
    public var tabID: UUID?
    public var sessions: [String]
    public private(set) var tasks: [ProjectTask] = []
    public private(set) var decisions: [String] = []
    /// The last thing the orchestrator was told about each pull request, by URL.
    public private(set) var pullRequestMarks: [String: String] = [:]
    /// The news last sent about each pull request, by URL, until the transcript shows that it arrived.
    private var sentNews: [String: SentNews] = [:]

    public var name: String { URL(filePath: folder).lastPathComponent }

    /// Antigravity's hook puts it between quotes in JSON, so it holds no quotes, backslashes or line breaks.
    public var instructions: String {
        let results = agent.harness.supports(.channelEvents)
            ? "Berth sends you a channel event when the checks of an open task’s pull request finish, or when it merges or closes, so end your turn instead of waiting for them."
            : "Every reply of project_update_task gives the current state and checks of each pull request, and Berth does not wake you for them, so don’t wait for them: end your turn and look again when you next work. Berth does not message you when a delegate finishes either, whatever the delegate tools say, so call delegate_wait until each one has before you end your turn."
        return "You are the orchestrator of this folder, which may hold several repositories. Berth, the app that runs this session, keeps it as the one place where the user hands you work for the folder and reads your replies. Next to them it shows your tasks and open questions. Track each request as a task of its own with project_update_task: one stable key per task, reused for every update, a short title that names the repository, and every pull request attached. Delegate independent work when you can, give each delegate the key of its task so that it can update it, pass findings between agents, and follow dependencies through to verification. Keep a task open until its pull request has merged. \(results) Keep every decision you need from the user in project_set_questions, each with the question, its consequence and your recommendation. Each call replaces the list, so repeat the ones still open and clear them once they are answered."
    }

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
        sentNews = try container.decodeIfPresent([String: SentNews].self, forKey: .sentNews) ?? [:]
    }

    /// Returns what the orchestrator has not been told yet, in a session that holds `entries`.
    public mutating func pullRequestNews(receivedIn entries: [RemoteEntry] = [], _ status: (PullRequestLink) -> (state: PullRequestState, checks: PullRequestChecks.State?, head: String?)?) -> [PullRequestNews] {
        var news: [PullRequestNews] = []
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
                let item = event.map { PullRequestNews(url: url, event: $0, head: head ?? "", task: task.id) }
                let known = pullRequestMarks[url]
                let wasAlreadySettled = known == nil && [.merged, .closed].contains(state)
                let sent = sentNews[url]
                if let item, item.mark != known, !wasAlreadySettled, sent?.line != item.line || sent.map({ item.hasArrived(in: entries, since: $0.date) }) != true {
                    news.append(item)
                } else {
                    pullRequestMarks[url] = item?.mark ?? ""
                    sentNews[url] = nil
                }
            }
        }
        return news
    }

    public func hasSent(_ news: PullRequestNews, since date: Date = .distantPast) -> Bool {
        sentNews[news.url].map { $0.line == news.line && $0.date >= date } == true
    }

    public mutating func markSent(_ news: [PullRequestNews], at date: Date) {
        for item in news { sentNews[item.url] = SentNews(line: item.line, date: date) }
    }

    public mutating func markTold(_ news: [PullRequestNews]) {
        for item in news {
            pullRequestMarks[item.url] = item.mark
            sentNews[item.url] = nil
        }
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
