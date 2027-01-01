import Foundation

public enum CodexRollout {
    static let headBytes = 256 * 1024
    static let tailBytes = 256 * 1024
    static let maxTailBytes = 8 * 1024 * 1024
    static let maxTitleLength = 120
    static let excludedOriginators: Set<String> = ["codex_exec", "Claude Code"]
    static let summaryKeywords = ["session_meta", "turn_context", "thread_settings_applied", "user_message", "agent_message", "token_count", "compacted", "UserMessage", "AgentMessage"].map { Data($0.utf8) }
    static let turnEvents = ["task_started", "task_complete", "turn_aborted"]
    static let turnKeywords = turnEvents.map { Data($0.utf8) }

    public static func summary(of url: URL, name: String? = nil, pullRequests: [PullRequestLink]? = nil) -> SessionSummary? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.intValue, size > 0,
              let modified = attributes[.modificationDate] as? Date,
              let handle = try? FileHandle(forReadingFrom: url)
        else { return nil }

        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: headBytes)) ?? Data()
        let headRecords = records(in: head, dropFirst: false, dropLast: size > head.count)
        guard let meta = headRecords.first(where: { $0.type == "session_meta" })?.payload, isInteractive(meta),
              let tailRecords = tail(of: handle, size: size)
        else { return nil }

        let firstPrompt = headRecords.lazy.compactMap(\.prompt).first.map(Handoff.message(in:))
        let recordedName = name.flatMap { $0.isEmpty || Handoff.startsWithBlock($0) ? nil : $0 }
        guard let title = recordedName ?? firstPrompt else { return nil }

        let id = meta.id ?? String(url.deletingPathExtension().lastPathComponent.suffix(36))
        let started = meta.timestamp.flatMap(date)
        let cwd = tailRecords.last { $0.type == "turn_context" && $0.payload?.cwd != nil }?.payload?.cwd ?? meta.cwd
        guard let cwd else { return nil }

        let settings = tailRecords.lazy.reversed().compactMap(\.modelSettings).first ?? headRecords.lazy.reversed().compactMap(\.modelSettings).first
        let model = settings?.model
        let effort = settings?.effort
        let branch = meta.git?.branch.flatMap { $0.isEmpty || $0 == "HEAD" ? nil : $0 }
        let lastTyped = tailRecords.last { $0.prompt != nil }?.timestamp.flatMap(date)
        let lastConversation = tailRecords.last { $0.isConversation }?.timestamp.flatMap(date)
        let lastOutput = (tailRecords.last(where: \.isOutput) ?? headRecords.last(where: \.isOutput))?.timestamp.flatMap(date)
        let tokens = tailRecords.lastIndex { $0.payload?.info?.lastInput != nil }
        let compaction = tailRecords.lastIndex { $0.type == "compacted" }
        let context: SessionContext? = if let tokens, let model, tokens > compaction ?? -1, let input = tailRecords[tokens].payload?.info?.lastInput {
            SessionContext(model: model, tokens: input, window: tailRecords[tokens].payload?.info?.window, modelName: model, effort: effort)
        } else {
            nil
        }
        return SessionSummary(
            id: id,
            cwd: cwd,
            title: String(title.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(maxTitleLength)),
            lastActivity: lastConversation ?? headRecords.last { $0.isConversation }?.timestamp.flatMap(date) ?? modified,
            lastPrompt: lastTyped ?? headRecords.last { $0.prompt != nil }?.timestamp.flatMap(date) ?? started ?? modified,
            lastTypedPrompt: lastTyped,
            lastOutput: lastOutput ?? lastTyped ?? started,
            branch: branch,
            pullRequests: pullRequests ?? Self.pullRequests(in: url, from: 0).links,
            issueRefs: (headRecords + tailRecords).compactMap(\.prompt).flatMap(IssueRef.typed).reduce(into: []) { refs, ref in
                if !refs.contains(ref) { refs.append(ref) }
            },
            issueNumbers: (headRecords + tailRecords).compactMap(\.prompt).flatMap(IssueRef.shortNumbers).reduce(into: []) { numbers, number in
                if !numbers.contains(number) { numbers.append(number) }
            },
            context: context,
            modelSettings: settings,
            agent: .codex,
            startedAt: started,
            titleIsDerived: recordedName == nil
        )
    }

    static let pullKeyword = Data("/pull/".utf8)
    static let commandKeyword = Data("gh pr".utf8)
    static let callKeyword = Data(#""function_call""#.utf8)
    static let outputKeywords = ["function_call_output", "custom_tool_call_output", "item_completed"].map { Data($0.utf8) }

    static func pullRequests(in url: URL, from offset: Int) -> (links: [PullRequestLink], referenced: [PullRequestLink], end: Int) {
        guard let handle = try? FileHandle(forReadingFrom: url), (try? handle.seek(toOffset: UInt64(max(0, offset)))) != nil else { return ([], [], offset) }

        defer { try? handle.close() }
        let decoder = JSONDecoder()
        let limit = 4 * 1024 * 1024
        var links: [PullRequestLink] = []
        var referenced: [PullRequestLink] = []
        var seen = Set<PullRequestLink>()
        var end = max(0, offset)
        var dropping = false
        while let data = try? handle.read(upToCount: limit), !data.isEmpty {
            guard let newline = data.lastIndex(of: UInt8(ascii: "\n")) else {
                if data.count < limit { break }
                dropping = true
                end += data.count
                continue
            }

            let consumed = newline + 1
            for line in linesMentioningPullRequests(in: data.prefix(consumed), dropFirst: dropping) {
                guard let record = try? decoder.decode(CodexTranscript.Record.self, from: line) else { continue }

                let payload = record.payload
                let output: String
                if record.type == "response_item", payload.type == "function_call" {
                    let values = (try? decoder.decode(CodexTranscript.Arguments.self, from: Data((payload.arguments ?? "").utf8)).strings) ?? [:]
                    referenced += PullRequestCommand.links(in: values.values.joined(separator: "\n")).filter { !referenced.contains($0) }
                    continue
                }
                if record.type == "response_item", payload.type == "function_call_output" || payload.type == "custom_tool_call_output" {
                    output = payload.output?.text ?? ""
                } else if record.type == "event_msg", payload.type == "item_completed", payload.item?.type == "CommandExecution" {
                    output = payload.item?.aggregatedOutput ?? ""
                } else {
                    continue
                }
                for text in output.components(separatedBy: "\n") {
                    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard text.range(of: #"^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+$"#, options: .regularExpression) != nil else { continue }

                    let parts = text.split(separator: "/")
                    guard let number = parts.last.flatMap({ Int($0) }) else { continue }

                    let link = PullRequestLink(repository: "\(parts[2])/\(parts[3])", number: number)
                    if seen.insert(link).inserted { links.append(link) }
                }
            }
            dropping = false
            end += consumed
            guard (try? handle.seek(toOffset: UInt64(end))) != nil else { break }
        }
        return (links, referenced, end)
    }

    static func linesMentioningPullRequests(in data: Data, dropFirst: Bool) -> [Data] {
        data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return [] }

            let contains = { (line: UnsafeRawBufferPointer, keyword: Data) in
                keyword.withUnsafeBytes { memmem(line.baseAddress, line.count, $0.baseAddress, keyword.count) != nil }
            }
            var lines: [Data] = []
            var start = 0
            var skipping = dropFirst
            while start < buffer.count {
                let end = memchr(base + start, 0x0A, buffer.count - start).map { base.distance(to: $0) } ?? buffer.count
                defer { start = end + 1 }
                guard end > start else { continue }

                if skipping {
                    skipping = false
                    continue
                }
                let line = UnsafeRawBufferPointer(rebasing: buffer[start..<end])
                let isOutput = contains(line, pullKeyword) && outputKeywords.contains { contains(line, $0) }
                let isCommand = contains(line, commandKeyword) && contains(line, callKeyword)
                if isOutput || isCommand { lines.append(Data(line)) }
            }
            return lines
        }
    }

    static func isInteractive(_ meta: Record.Payload) -> Bool {
        (meta.threadSource ?? "user") == "user" && meta.source != "exec" && !excludedOriginators.contains(meta.originator ?? "")
    }

    static func date(_ timestamp: String) -> Date? {
        try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(timestamp)
    }

    static func tail(of handle: FileHandle, size: Int) -> [Record]? {
        var window = tailBytes
        while true {
            let offset = max(0, size - window)
            guard (try? handle.seek(toOffset: UInt64(offset))) != nil else { return nil }

            let data = (try? handle.readToEnd()) ?? Data()
            let found = records(in: data, dropFirst: offset > 0, dropLast: false)
            if offset == 0 || window >= maxTailBytes || found.contains(where: { $0.prompt != nil }) && found.contains(where: { $0.type == "turn_context" }) { return found }

            window *= 2
        }
    }

    public static func mode(of url: URL) -> ModeTracking? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 0,
              let handle = try? FileHandle(forReadingFrom: url)
        else { return nil }

        defer { try? handle.close() }
        guard let turn = tail(of: handle, size: size)?.last(where: { $0.type == "turn_context" && $0.payload?.collaborationMode?.mode != nil })?.payload else { return nil }

        let working = turn.approvalPolicy == "never" ? "dontAsk" : turn.approvalsReviewer == "auto_review" ? "auto" : "default"
        return ModeTracking(start: turn.collaborationMode?.mode == "plan" ? "plan" : working, cycle: PermissionModeCycle(fixedOrder: [working, "plan"]))
    }

    static func turnState(of url: URL) -> (isOpen: Bool, modified: Date, error: String?, question: String?)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let modified = attributes[.modificationDate] as? Date,
              let size = (attributes[.size] as? NSNumber)?.intValue
        else { return nil }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return (false, modified, nil, nil) }

        defer { try? handle.close() }
        let start = max(0, size - tailBytes)
        guard (try? handle.seek(toOffset: UInt64(max(0, start - 1)))) != nil,
              let data = try? handle.read(upToCount: tailBytes + 1)
        else { return (false, modified, nil, nil) }

        let dropFirst = start > 0 && data.first != UInt8(ascii: "\n")
        let latest = records(in: data, dropFirst: dropFirst, dropLast: false, keywords: turnKeywords).last { record in
            record.type == "event_msg" && turnEvents.contains(record.payload?.type ?? "")
        }
        let error = latest?.payload?.error?.message?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (
            isOpen: latest.map { $0.payload?.type == "task_started" } ?? (start > 0),
            modified: modified,
            error: error?.isEmpty == false && latest?.payload?.type != "task_started" ? error : nil,
            question: latest?.payload?.lastAgentMessage.flatMap(SessionRecap.question)
        )
    }

    static func records(in data: Data, dropFirst: Bool, dropLast: Bool, keywords: [Data] = summaryKeywords) -> [Record] {
        let decoder = JSONDecoder()
        let lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
        return lines.dropFirst(dropFirst ? 1 : 0).dropLast(dropLast ? 1 : 0).compactMap { line in
            guard keywords.contains(where: { line.range(of: $0) != nil }) else { return nil }

            return try? decoder.decode(Record.self, from: Data(line))
        }
    }

    struct Git: Decodable {
        let branch: String?
    }

    struct Info: Decodable {
        enum CodingKeys: String, CodingKey {
            case window = "model_context_window", usage = "last_token_usage"
        }

        enum UsageKeys: String, CodingKey { case input = "input_tokens" }

        let lastInput: Int?
        let window: Int?

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            window = try? container.decode(Int.self, forKey: .window)
            lastInput = (try? container.nestedContainer(keyedBy: UsageKeys.self, forKey: .usage))
                .flatMap { try? $0.decode(Int.self, forKey: .input) }
        }
    }

    struct Settings: Decodable {
        let model: String?
        let reasoningEffort: String?

        enum CodingKeys: String, CodingKey {
            case model
            case reasoningEffort = "reasoning_effort"
        }
    }

    struct CollaborationMode: Decodable {
        let mode: String?
        let settings: Settings?
    }

    struct Record: Decodable {
        struct Payload: Decodable {
            let type: String?
            let id: String?
            let timestamp: String?
            let cwd: String?
            let originator: String?
            let threadSource: String?
            let source: String?
            let git: CodexRollout.Git?
            let message: String?
            let model: String?
            let effort: String?
            let threadSettings: Settings?
            let collaborationMode: CollaborationMode?
            let approvalPolicy: String?
            let approvalsReviewer: String?
            let info: CodexRollout.Info?
            let item: CodexTranscript.Item?
            let error: CodexTranscript.Failure?
            let lastAgentMessage: String?

            enum CodingKeys: String, CodingKey {
                case type, id, timestamp, cwd, originator, source, git, message, model, effort, info, item, error
                case threadSource = "thread_source", threadSettings = "thread_settings", collaborationMode = "collaboration_mode"
                case approvalPolicy = "approval_policy", approvalsReviewer = "approvals_reviewer", lastAgentMessage = "last_agent_message"
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                type = try? container.decode(String.self, forKey: .type)
                id = try? container.decode(String.self, forKey: .id)
                timestamp = try? container.decode(String.self, forKey: .timestamp)
                cwd = try? container.decode(String.self, forKey: .cwd)
                originator = try? container.decode(String.self, forKey: .originator)
                threadSource = try? container.decode(String.self, forKey: .threadSource)
                source = try? container.decode(String.self, forKey: .source)
                git = try? container.decode(CodexRollout.Git.self, forKey: .git)
                message = try? container.decode(String.self, forKey: .message)
                model = try? container.decode(String.self, forKey: .model)
                effort = try? container.decode(String.self, forKey: .effort)
                threadSettings = try? container.decode(Settings.self, forKey: .threadSettings)
                collaborationMode = try? container.decode(CollaborationMode.self, forKey: .collaborationMode)
                approvalPolicy = try? container.decode(String.self, forKey: .approvalPolicy)
                approvalsReviewer = try? container.decode(String.self, forKey: .approvalsReviewer)
                info = try? container.decode(CodexRollout.Info.self, forKey: .info)
                item = try? container.decode(CodexTranscript.Item.self, forKey: .item)
                error = try? container.decode(CodexTranscript.Failure.self, forKey: .error)
                lastAgentMessage = try? container.decode(String.self, forKey: .lastAgentMessage)
            }
        }

        let timestamp: String?
        let type: String?
        let payload: Payload?

        var modelSettings: SessionModelSettings? {
            if type == "event_msg", payload?.type == "thread_settings_applied", let settings = payload?.threadSettings, let model = settings.model {
                return SessionModelSettings(model: model, effort: settings.reasoningEffort)
            }
            guard type == "turn_context", let payload, let model = payload.model ?? payload.collaborationMode?.settings?.model else { return nil }

            return SessionModelSettings(model: model, effort: payload.effort ?? payload.collaborationMode?.settings?.reasoningEffort)
        }

        var prompt: String? {
            guard type == "event_msg" else { return nil }

            let message: String? = if payload?.type == "user_message" {
                payload?.message
            } else if payload?.type == "item_completed", payload?.item?.type == "UserMessage" {
                payload?.item?.content?.filter { $0.type == "text" }.compactMap(\.text).joined(separator: "\n")
            } else {
                nil
            }
            guard let text = message?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }

            return text
        }

        var isConversation: Bool {
            type == "event_msg" && (payload?.type == "user_message" || payload?.type == "agent_message" || payload?.type == "item_completed" && ["UserMessage", "AgentMessage"].contains(payload?.item?.type ?? ""))
        }

        var isOutput: Bool {
            type == "event_msg" && (payload?.type == "agent_message" || payload?.type == "item_completed" && payload?.item?.type == "AgentMessage")
        }
    }
}

public struct CodexIndex: SessionIndex {
    struct Entry: Codable, Equatable, Sendable {
        let modified: Date
        let size: Int
        let name: String?
        let summary: SessionSummary?
        let pullRequests: [PullRequestLink]
        let referenced: [PullRequestLink]
        let scannedEnd: Int
    }

    private struct IndexLine: Decodable {
        let id: String
        let threadName: String?

        enum CodingKeys: String, CodingKey {
            case id, threadName = "thread_name"
        }
    }

    public let root: URL
    private let cacheURL: URL?
    private var entries: [String: Entry] = [:]
    private var isLoaded = false
    private var isUnsaved = false
    private var savedAt = Date.distantPast

    public init(root: URL, cache: URL? = nil) {
        self.root = root
        cacheURL = cache
    }

    public static func home(environment: [String: String], user: URL) -> URL {
        environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : URL(filePath: $0) } ?? user.appending(path: ".codex")
    }

    public mutating func refresh() -> [SessionSummary] {
        if !isLoaded, let cacheURL { entries = ScanCache.load(from: cacheURL) }
        isLoaded = true
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let names = Self.names(in: root.appending(path: "session_index.jsonl"))
        let files = FileManager.default.enumerator(at: root.appending(path: "sessions"), includingPropertiesForKeys: keys)?
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "jsonl" && $0.lastPathComponent.hasPrefix("rollout-") } ?? []
        let previous = entries
        let candidates = files.compactMap { file -> (file: URL, modified: Date, size: Int, name: String?)? in
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let modified = values.contentModificationDate, let size = values.fileSize
            else { return nil }

            return (file, modified, size, names[String(file.deletingPathExtension().lastPathComponent.suffix(36))])
        }
        let isCached = { (candidate: (file: URL, modified: Date, size: Int, name: String?)) in
            previous[candidate.file.path].map { $0.modified == candidate.modified && $0.size == candidate.size && $0.name == candidate.name } ?? false
        }
        let stale = candidates.filter { !isCached($0) }
        let parsed = ScanCache.parallelMap(stale) { candidate in
            Self.parse(candidate.file, modified: candidate.modified, size: candidate.size, name: candidate.name, cached: previous[candidate.file.path])
        }
        let next = Dictionary(candidates.filter(isCached).compactMap { candidate in previous[candidate.file.path].map { (candidate.file.path, $0) } } + zip(stale, parsed).map { ($0.file.path, $1) }) { $1 }
        isUnsaved = isUnsaved || next != entries
        entries = next
        if let cacheURL, isUnsaved, Date.now.timeIntervalSince(savedAt) >= ScanCache.saveInterval {
            ScanCache.save(entries, to: cacheURL)
            isUnsaved = false
            savedAt = .now
        }
        return next.values.compactMap(\.summary)
    }

    private static func parse(_ file: URL, modified: Date, size: Int, name: String?, cached: Entry?) -> Entry {
        let reset = size < (cached?.size ?? 0)
        let earlier = reset ? [] : cached?.pullRequests ?? []
        let earlierReferenced = reset ? [] : cached?.referenced ?? []
        let earlierEnd = reset ? 0 : cached?.scannedEnd ?? 0
        guard var summary = CodexRollout.summary(of: file, name: name, pullRequests: earlier) else {
            return Entry(modified: modified, size: size, name: name, summary: cached?.summary, pullRequests: earlier, referenced: earlierReferenced, scannedEnd: earlierEnd)
        }

        let scanned = CodexRollout.pullRequests(in: file, from: earlierEnd)
        let links = scanned.links.reduce(into: earlier) { links, link in
            if !links.contains(link) { links.append(link) }
        }
        let referenced = scanned.referenced.reduce(into: earlierReferenced) { links, link in
            if !links.contains(link) { links.append(link) }
        }
        summary.pullRequests = links
        summary.referencedPullRequests = referenced
        return Entry(modified: modified, size: size, name: name, summary: summary, pullRequests: links, referenced: referenced, scannedEnd: scanned.end)
    }

    public func url(ofSession id: String) -> URL? {
        entries.first { $0.value.summary?.id == id }.map { URL(filePath: $0.key) }
    }

    public var searchSources: [TranscriptSearchIndex.Source] {
        entries.compactMap { path, entry in
            entry.summary.map { TranscriptSearchIndex.Source(sessionID: $0.id, url: URL(filePath: path), modified: entry.modified, size: entry.size, agent: .codex) }
        }
    }

    static func names(in url: URL) -> [String: String] {
        let decoder = JSONDecoder()
        let lines = ((try? Data(contentsOf: url)) ?? Data()).split(separator: UInt8(ascii: "\n"))
        return lines.reduce(into: [:]) { names, line in
            guard let entry = try? decoder.decode(IndexLine.self, from: Data(line)) else { return }

            names[entry.id] = entry.threadName
        }
    }
}
