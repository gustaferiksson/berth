import Foundation

public struct ProjectLog: Sendable {
    private static let instructions = """


    [Berth Projects]
    You are this folder’s persistent orchestrator. Track each request separately across repositories. Report each task when started and whenever its status changes on a plain line in this format: TASK <stable-key> <todo|doing|blocked|done> <short title including repository>. Use one unique key per task and reuse it for updates. Example: TASK api-1 doing Update billing API. Attach each pull request on a separate line using TASK PR <stable-key> <GitHub PR URL>. Delegate independent work when available, pass findings between agents, and follow dependencies through verification. Keep routine progress out of the briefing. Log each outcome in your replies with repo, changes, tests, evidence links and remaining work. End every turn with one plain line per outstanding human decision starting with NEEDS YOU followed by a space, the question, consequence and recommendation. Repeat unresolved decisions. When none remain, end with ALL CLEAR on its own line.
    """

    public static func message(_ request: String) -> String {
        request + instructions
    }

    public private(set) var entries: [RemoteEntry] = []
    public private(set) var decisions: [String] = []
    public private(set) var tasks: [ProjectTask] = []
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
            if entry.kind == .prompt, entry.text.hasSuffix(Self.instructions) {
                entry.text.removeLast(Self.instructions.count)
            }
            if entry.kind == .reply {
                let lines = entry.text.trimmingCharacters(in: .whitespacesAndNewlines).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                for line in lines where line.hasPrefix("TASK ") {
                    let fields = line.split(separator: " ", maxSplits: 3)
                    guard fields.count == 4, fields[1].count <= 64, let state = ProjectTask.State(rawValue: String(fields[2])) else { continue }

                    let task = ProjectTask(id: String(fields[1]), state: state, title: String(fields[3].prefix(300)))
                    if let index = tasks.firstIndex(where: { $0.id == task.id }) {
                        tasks[index] = ProjectTask(id: task.id, state: task.state, title: task.title, pullRequests: tasks[index].pullRequests)
                    } else {
                        tasks.append(task)
                    }
                }

                for line in lines where line.hasPrefix("TASK PR ") {
                    let fields = line.split(separator: " ")
                    guard fields.count == 4, let index = tasks.firstIndex(where: { $0.id == fields[2] }),
                          let link = PullRequestLink.parse(String(fields[3])),
                          let url = URL(string: "https://github.com/\(link.repository)/pull/\(link.number)") else { continue }

                    let known = tasks[index].pullRequests ?? []
                    if !known.contains(where: { PullRequestLink.parse($0.url.absoluteString) == link }) {
                        tasks[index].pullRequests = known + [RemotePullRequest(number: link.number, state: "Unknown", url: url)]
                    }
                }

                let questions = lines.compactMap { line -> String? in
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    guard trimmed.hasPrefix("NEEDS YOU ") else { return nil }

                    return String(trimmed.dropFirst("NEEDS YOU ".count))
                }
                if !questions.isEmpty {
                    decisions = questions
                } else if lines.last == "ALL CLEAR" {
                    decisions.removeAll()
                    entry.text = lines.dropLast().joined(separator: "\n")
                }
            }
            if !entry.text.isEmpty || entry.kind == .toolUse { entries.append(entry) }
        }
    }
}
