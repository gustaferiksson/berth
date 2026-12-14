import Foundation

public struct AntigravityIndex: SessionIndex {
    private struct HistoryLine: Decodable, Sendable {
        let display: String
        let timestamp: Double
        let workspace: String
        let conversationId: String?
        let type: String?
    }

    private struct History: Sendable {
        var oldest: HistoryLine
        var newest: HistoryLine
        var firstPrompt: HistoryLine?
        var lastPrompt: Double?
        var cleared: Double?

        mutating func record(_ line: HistoryLine) {
            if line.timestamp < oldest.timestamp { oldest = line }
            if line.timestamp >= newest.timestamp { newest = line }
            if line.type == "slash_command", line.display == "/clear" { cleared = max(cleared ?? line.timestamp, line.timestamp) }
            guard line.type != "slash_command" else { return }

            if line.timestamp < firstPrompt?.timestamp ?? .infinity { firstPrompt = line }
            lastPrompt = max(lastPrompt ?? line.timestamp, line.timestamp)
        }
    }

    private struct CachedTitle: Sendable {
        let transcript: AntigravityTranscript?
        let annotationModified: Date?
        let title: String?
        let context: SessionContext?
        let lastOutput: Date?
        let pullRequests: [PullRequestLink]
        let issueRefs: [IssueRef]
        let issueNumbers: [Int]
        let referenced: [PullRequestLink]
        let scannedEnd: Int
        let isTitleRecorded: Bool
    }

    public let root: URL
    private var history: [String: History] = [:]
    private var historyOffset = 0
    private var historySize = 0
    private var historyInode: UInt64?
    private var titles: [String: CachedTitle] = [:]
    private var workspaces: [String: String] = [:]

    public init(root: URL) {
        self.root = root
    }

    public static func home(user: URL) -> URL {
        user.appending(path: ".gemini/antigravity-cli")
    }

    public mutating func refresh() -> [SessionSummary] {
        readHistory()
        readWorkspaces()
        let unlisted = workspaces.compactMap { id, workspace -> (String, History)? in
            guard history[id] == nil, let started = creationDate(ofSession: id) else { return nil }

            let line = HistoryLine(display: "", timestamp: started.timeIntervalSince1970 * 1000, workspace: workspace, conversationId: id, type: nil)
            return (id, History(oldest: line, newest: line))
        }
        return history.merging(unlisted) { current, _ in current }.compactMap { id, entry in
            guard let url = transcriptURL(for: id), FileManager.default.fileExists(atPath: root.appending(path: "conversations/\(id).db").path) else { return nil }

            let transcript = AntigravityTranscript(url)
            let annotation = root.appending(path: "annotations/\(id).pbtxt")
            let annotationModified = (try? annotation.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            let cached = titles[id]
            if cached == nil || cached?.transcript != transcript || cached?.annotationModified != annotationModified {
                let earlier = cached.flatMap { $0.transcript?.url == transcript?.url && $0.scannedEnd <= transcript?.size ?? 0 ? $0 : nil }
                let found = transcript?.references(from: earlier?.scannedEnd ?? 0)
                let knownPullRequests = earlier?.pullRequests ?? []
                let knownIssues = earlier?.issueRefs ?? []
                let knownNumbers = earlier?.issueNumbers ?? []
                let knownReferenced = earlier?.referenced ?? []
                let recordedTitle = annotationModified.flatMap { _ in Self.annotationTitle(in: annotation) }.flatMap { Handoff.startsWithBlock($0) ? nil : $0 }
                titles[id] = CachedTitle(
                    transcript: transcript, annotationModified: annotationModified,
                    title: (recordedTitle ?? transcript?.firstPrompt().map(Handoff.message(in:))).map(Self.displayTitle),
                    context: transcript?.lastContext(),
                    lastOutput: transcript?.lastOutput() ?? earlier?.lastOutput,
                    pullRequests: knownPullRequests + (found?.pullRequests ?? []).filter { !knownPullRequests.contains($0) },
                    issueRefs: knownIssues + (found?.issueRefs ?? []).filter { !knownIssues.contains($0) },
                    issueNumbers: knownNumbers + (found?.issueNumbers ?? []).filter { !knownNumbers.contains($0) },
                    referenced: knownReferenced + (found?.referenced ?? []).filter { !knownReferenced.contains($0) },
                    scannedEnd: found?.end ?? 0,
                    isTitleRecorded: recordedTitle != nil
                )
            }

            let started = Date(timeIntervalSince1970: entry.oldest.timestamp / 1000)
            let lastPrompt = entry.lastPrompt.map { Date(timeIntervalSince1970: $0 / 1000) }
            return SessionSummary(
                id: id,
                cwd: entry.newest.workspace,
                title: titles[id]?.title ?? (entry.oldest.display.isEmpty ? "New \(Agent.antigravity.name) Session" : Self.displayTitle(entry.firstPrompt?.display ?? entry.oldest.display)),
                lastActivity: transcript?.modified ?? lastPrompt ?? started,
                lastPrompt: lastPrompt ?? started,
                lastTypedPrompt: lastPrompt,
                lastOutput: titles[id]?.lastOutput ?? lastPrompt ?? started,
                pullRequests: titles[id]?.pullRequests ?? [],
                issueRefs: titles[id]?.issueRefs ?? [],
                issueNumbers: titles[id]?.issueNumbers ?? [],
                referencedPullRequests: titles[id]?.referenced ?? [],
                context: titles[id]?.context,
                agent: .antigravity,
                startedAt: started,
                titleIsDerived: titles[id]?.isTitleRecorded != true,
                clearedAt: entry.cleared.map { Date(timeIntervalSince1970: $0 / 1000) }
            )
        }
    }

    public func url(ofSession id: String) -> URL? {
        guard let url = transcriptURL(for: id), AntigravityTranscript(url) != nil else { return nil }

        return url
    }

    public var searchSources: [TranscriptSearchIndex.Source] {
        Set(history.keys).union(workspaces.keys).compactMap { id in
            guard let url = url(ofSession: id), let transcript = AntigravityTranscript(url) else { return nil }

            return TranscriptSearchIndex.Source(sessionID: id, url: url, modified: transcript.modified, size: transcript.size, agent: .antigravity)
        }
    }

    private func transcriptURL(for id: String) -> URL? {
        guard id.utf8.count == 36, UUID(uuidString: id) != nil else { return nil }

        return root.appending(path: "brain/\(id)/.system_generated/logs/transcript_full.jsonl")
    }

    private func creationDate(ofSession id: String) -> Date? {
        let database = root.appending(path: "conversations/\(id).db")
        return (try? database.resourceValues(forKeys: [.creationDateKey]))?.creationDate
    }

    private mutating func readWorkspaces() {
        let url = root.appending(path: "cache/last_conversations.json")
        guard let data = try? Data(contentsOf: url), let latest = try? JSONDecoder().decode([String: String].self, from: data) else { return }

        for (workspace, id) in latest where id.utf8.count == 36 && UUID(uuidString: id) != nil { workspaces[id] = workspace }
    }

    private mutating func readHistory() {
        let url = root.appending(path: "history.jsonl")
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = attributes?[.size] as? Int ?? 0
        let inode = attributes?[.systemFileNumber] as? UInt64
        if inode != historyInode || size < historySize {
            history.removeAll()
            titles.removeAll()
            historyOffset = 0
        }
        historyInode = inode
        historySize = size
        guard size > historyOffset, let handle = try? FileHandle(forReadingFrom: url) else { return }

        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: UInt64(historyOffset))) != nil else { return }

        let decoder = JSONDecoder()
        let newline = UInt8(ascii: "\n")
        var remaining = size - historyOffset
        var partial = Data()
        while remaining > 0, let chunk = try? handle.read(upToCount: min(remaining, 256 * 1024)), !chunk.isEmpty {
            remaining -= chunk.count
            guard let end = chunk.lastIndex(of: newline) else {
                partial.append(chunk)
                continue
            }

            let complete = partial + chunk[...end]
            historyOffset += complete.count
            partial = Data(chunk[(end + 1)...])
            for bytes in complete.split(separator: newline) {
                guard let line = try? decoder.decode(HistoryLine.self, from: Data(bytes)) else { continue }

                record(line)
            }
        }
        guard remaining == 0, !partial.isEmpty, let line = try? decoder.decode(HistoryLine.self, from: partial) else { return }

        record(line)
        historyOffset += partial.count
    }

    private mutating func record(_ line: HistoryLine) {
        guard let id = line.conversationId, id.utf8.count == 36, UUID(uuidString: id) != nil else { return }

        history[id, default: History(oldest: line, newest: line)].record(line)
    }

    private static func annotationTitle(in url: URL) -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              let match = text.firstMatch(of: /(?:^|\n)[ \t]*title[ \t]*:[ \t]*"((?:\\[^\n]|[^"\\\n])*)"/)
        else { return nil }

        let escapes: [Character: Character] = ["n": "\n", "r": "\r", "t": "\t"]
        var title = ""
        var escaped = false
        for character in match.1 {
            if escaped {
                title.append(escapes[character] ?? character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else {
                title.append(character)
            }
        }
        return title.allSatisfy(\.isWhitespace) ? nil : title
    }

    private static func displayTitle(_ text: String) -> String {
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(collapsed.prefix(Transcript.maxTitleLength))
    }
}
