import Foundation

public struct ProjectLog: Sendable {
    private static let marker = "\n\n[Berth Projects]\n"
    private static let instructions = """
    You are this folder’s persistent orchestrator. Track each request separately across repositories. Keep your tasks current with project_update_task: one stable key per task, reused for every update, a short title including the repository, and every pull request attached. Delegate independent work when available, give each delegate the key of its task so it can update it, pass findings between agents, and follow dependencies through verification. Keep a task open until its pull request has merged. Berth messages you when the checks of an open task’s pull request finish, or when it merges or closes, so end your turn instead of waiting for them. Keep routine progress out of the briefing. Log each outcome in your replies with repo, changes, tests, evidence links and remaining work. Keep every open human decision in project_set_questions, each with the question, consequence and recommendation. Each call replaces the list, so repeat unresolved decisions and clear them once answered.
    """

    public static func message(_ request: String) -> String {
        request + marker + instructions
    }

    public static func pullRequestMessage(_ news: [String]) -> String {
        """
        Berth sent this, not the user. Pull requests of open tasks changed:
        \(news.map { "- \($0)" }.joined(separator: "\n"))

        Continue the work that waited for this. If nothing did, update the tasks and end your turn. If the same failure keeps coming back, ask the user instead of trying again.
        """
    }

    public private(set) var entries: [RemoteEntry] = []
    private var offset: Int?
    private var queue: [String] = []

    public init() {}

    public func updating(from url: URL, agent: Agent) -> Self? {
        let harness = agent.harness
        guard let chunk = harness.readTranscript?(url, offset, queue) else { return nil }

        var log = chunk.isContinuation ? self : Self()
        if !chunk.isContinuation {
            var start = chunk.start
            var history: [[RemoteEntry]] = []
            while start > 0 {
                guard !Task.isCancelled, let earlier = harness.readEarlier?(url, start, TranscriptTail.earlierBytes), earlier.start < start else { return nil }

                history.append(earlier.entries.compactMap(Self.record))
                start = earlier.start
            }
            for entries in history.reversed() { log.apply(entries) }
        }
        log.append(chunk.entries)
        log.offset = chunk.end
        log.queue = chunk.queue
        return log
    }

    public mutating func append(_ batch: [RemoteEntry]) {
        apply(batch.compactMap(Self.record))
    }

    private static func record(_ entry: RemoteEntry) -> RemoteEntry? {
        let text: String
        switch entry.kind {
        case .toolUse:
            text = entry.command ?? entry.filePath ?? entry.detail ?? entry.text

        case .toolResult:
            guard entry.isError || entry.name == RemoteEntry.delegateResultName else { return nil }

            text = entry.text

        case .prompt, .reply:
            text = entry.text
        }
        return RemoteEntry(id: entry.id, kind: entry.kind, text: text, name: entry.name, isError: entry.isError, date: entry.date)
    }

    private mutating func apply(_ batch: [RemoteEntry]) {
        for var entry in batch {
            if entry.kind == .prompt, let added = entry.text.range(of: Self.marker, options: .backwards) {
                entry.text.removeSubrange(added.lowerBound...)
            }
            if !entry.text.isEmpty || entry.kind == .toolUse { entries.append(entry) }
        }
    }
}
