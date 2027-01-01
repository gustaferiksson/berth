import Foundation

public struct SessionContext: Sendable, Hashable, Codable {
    public let model: String
    public let tokens: Int
    public var window: Int?
    public var modelName: String?
    public var effort: String?

    public init(model: String, tokens: Int, window: Int? = nil, modelName: String? = nil, effort: String? = nil) {
        self.model = model
        self.tokens = tokens
        self.window = window
        self.modelName = modelName
        self.effort = effort
    }
}

public struct PullRequestLink: Sendable, Hashable, Codable {
    public let repository: String
    public let number: Int

    public init(repository: String, number: Int) {
        self.repository = repository
        self.number = number
    }

    public static func == (first: Self, second: Self) -> Bool {
        first.number == second.number && first.repository.lowercased() == second.repository.lowercased()
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(repository.lowercased())
        hasher.combine(number)
    }

    public static func parse(_ url: String) -> Self? {
        guard let match = url.wholeMatch(of: /https:\/\/(?:www\.)?github\.com\/([A-Za-z0-9-]+\/[A-Za-z0-9_.-]+)\/pull\/([0-9]+)\/?(?:[?#][^\s]*)?/),
              let number = Int(match.2), number > 0, let repository = validatedRepository(String(match.1))
        else { return nil }

        return Self(repository: repository, number: number)
    }

    public static func validatedRepository(_ repository: String) -> String? {
        guard let match = repository.wholeMatch(of: /([A-Za-z0-9]+(?:-[A-Za-z0-9]+)*)\/([A-Za-z0-9_.-]+)/),
              match.1.count <= 39, match.2.count <= 100, match.2 != ".", match.2 != ".."
        else { return nil }

        return repository
    }
}

public struct SessionModelSettings: Sendable, Hashable, Codable {
    public let model: String
    public let effort: String?
}

public struct SessionSummary: Sendable, Hashable, Identifiable, Codable {
    public let id: String
    public var cwd: String
    public var title: String
    public let lastActivity: Date
    public let lastPrompt: Date
    public let lastTypedPrompt: Date?
    public let lastOutput: Date?
    public var branch: String?
    public var branches: [String]
    public var pullRequests: [PullRequestLink]
    public let issueRefs: [IssueRef]
    public let createdIssues: [IssueRef]
    public let issueNumbers: [Int]
    public var referencedPullRequests: [PullRequestLink]
    public let continuedIn: String?
    public var originalCwd: String?
    public var checkout: String
    public var context: SessionContext?
    public let modelSettings: SessionModelSettings?
    public let agent: Agent
    public let startedAt: Date?
    public let recap: String?
    public let entrypoint: String?
    public let titleIsDerived: Bool
    public let clearedAt: Date?
    public let turnError: String?
    public let question: String?

    public var isHeadless: Bool { entrypoint == "sdk-cli" }

    public init(id: String, cwd: String, title: String, lastActivity: Date, lastPrompt: Date? = nil, lastTypedPrompt: Date? = nil, lastOutput: Date? = nil, branch: String? = nil, branches: [String]? = nil, pullRequests: [PullRequestLink] = [], issueRefs: [IssueRef] = [], createdIssues: [IssueRef] = [], issueNumbers: [Int] = [], referencedPullRequests: [PullRequestLink] = [], continuedIn: String? = nil, originalCwd: String? = nil, context: SessionContext? = nil, modelSettings: SessionModelSettings? = nil, agent: Agent = .claude, startedAt: Date? = nil, recap: String? = nil, entrypoint: String? = nil, titleIsDerived: Bool = false, clearedAt: Date? = nil, turnError: String? = nil, question: String? = nil) {
        self.id = id
        self.cwd = cwd
        checkout = cwd
        self.title = title
        self.lastActivity = lastActivity
        self.lastPrompt = lastPrompt ?? lastActivity
        self.lastTypedPrompt = lastTypedPrompt
        self.lastOutput = lastOutput ?? lastActivity
        self.branch = branch
        self.branches = branches ?? branch.map { [$0] } ?? []
        self.pullRequests = pullRequests
        self.issueRefs = issueRefs
        self.createdIssues = createdIssues
        self.issueNumbers = issueNumbers
        self.referencedPullRequests = referencedPullRequests
        self.continuedIn = continuedIn
        self.originalCwd = originalCwd
        self.context = context
        self.modelSettings = modelSettings
        self.agent = agent
        self.startedAt = startedAt
        self.recap = recap
        self.entrypoint = entrypoint
        self.titleIsDerived = titleIsDerived
        self.clearedAt = clearedAt
        self.turnError = turnError
        self.question = question
    }
}

public enum Transcript {
    static let headBytes = 32 * 1024
    static let tailBytes = 64 * 1024
    static let maxTailBytes = 8 * 1024 * 1024
    static let maxTitleLength = 120

    public static func summary(of url: URL, after known: (size: Int, lastPrompt: Date, branches: [String], pullRequests: [PullRequestLink], issueRefs: [IssueRef], context: SessionContext?)? = nil, lastOutput knownOutput: Date? = nil, createdIssues knownCreatedIssues: [IssueRef] = [], issueNumbers knownIssueNumbers: [Int] = [], referencedPullRequests knownReferenced: [PullRequestLink] = []) -> SessionSummary? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.intValue, size > 0,
              let modified = attributes[.modificationDate] as? Date,
              let handle = try? FileHandle(forReadingFrom: url)
        else { return nil }

        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: headBytes)) ?? Data()
        guard let (tailOffset, firstLineEnd, tailRecords, tailCreated, tailReferenced) = tail(of: handle, size: size) else { return nil }

        let known = known.flatMap { $0.size <= size ? $0 : nil }
        let earlierPrompt = tailOffset == 0 || lastPrompt(in: tailRecords) != nil ? nil : lastPrompt(
            in: handle,
            before: firstLineEnd,
            floor: max((known?.size ?? 0) - tailBytes, 0)
        ) ?? known?.lastPrompt
        return summary(
            id: url.deletingPathExtension().lastPathComponent,
            folder: url.deletingLastPathComponent().lastPathComponent,
            modified: modified,
            head: records(in: head, dropFirst: false, dropLast: size > head.count),
            tail: tailRecords,
            earlierPrompt: earlierPrompt,
            earlierOutput: knownOutput,
            earlierBranches: known?.branches ?? [],
            earlierPullRequests: known?.pullRequests ?? [],
            earlierIssueRefs: known?.issueRefs ?? [],
            createdIssues: createdIssues(in: head, dropFirst: false) + tailCreated,
            earlierCreatedIssues: knownCreatedIssues,
            earlierIssueNumbers: knownIssueNumbers,
            referencedPullRequests: referencedPullRequests(in: head, dropFirst: false) + tailReferenced,
            earlierReferencedPullRequests: knownReferenced,
            earlierContext: known.flatMap { tailOffset <= $0.size ? $0.context : nil }
        )
    }

    struct Mark: Sendable, Equatable {
        let end: Int
        let preceding: Data
        let windowedEnd: Int
    }

    static let markBytes = 128

    static func mark(of url: URL, size: Int) -> Mark? {
        let start = max(0, size - markBytes)
        guard size > 0, let handle = try? FileHandle(forReadingFrom: url) else { return nil }

        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: UInt64(start))) != nil, let preceding = try? handle.read(upToCount: size - start),
              preceding.count == size - start, preceding.last == UInt8(ascii: "\n")
        else { return nil }

        return Mark(end: size, preceding: preceding, windowedEnd: size)
    }

    // Nil on a rewrite (the bytes before the mark changed), when new lines carry a title or move the folder, or once a tail window has been folded,
    // so the windowed read still runs at least once per tail window and drops what left the tail
    static func summary(of url: URL, appendingTo previous: SessionSummary, after mark: Mark, size: Int, modified: Date) -> (summary: SessionSummary, mark: Mark)? {
        // Issue creation pairs a call with its result line, which can sit before the mark, so that scan reaches back one tail window
        let start = max(0, mark.end - tailBytes)
        let markOffset = mark.end - start
        guard size > mark.end, size - mark.windowedEnd <= tailBytes, let handle = try? FileHandle(forReadingFrom: url) else { return nil }

        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: UInt64(start))) != nil, let data = try? handle.read(upToCount: size - start), data.count > markOffset,
              data[(markOffset - mark.preceding.count)..<markOffset] == mark.preceding, let lastNewline = data.lastIndex(of: UInt8(ascii: "\n"))
        else { return nil }

        let end = lastNewline + 1
        let appended = Data(data[markOffset..<end])
        let next = Mark(end: start + end, preceding: Data(data[max(0, end - markBytes)..<end]), windowedEnd: mark.windowedEnd)
        let records = records(in: appended, dropFirst: false, dropLast: false)
        let resolvesInWindow = records.contains { record in
            record.customTitle != nil || record.aiTitle != nil || record.summary != nil || record.agentName != nil
                || record.relocatedCwd != nil || record.type == "worktree-state" || record.worktreeSession != nil
        }
        guard !resolvesInWindow else { return nil }

        let summary = summary(
            id: previous.id,
            folder: url.deletingLastPathComponent().lastPathComponent,
            modified: modified,
            head: [],
            tail: records,
            earlierPrompt: previous.lastPrompt,
            earlierOutput: previous.lastOutput,
            earlierBranches: previous.branches,
            earlierPullRequests: previous.pullRequests,
            earlierIssueRefs: previous.issueRefs,
            createdIssues: createdIssues(in: Data(data[..<end]), dropFirst: start > 0),
            earlierCreatedIssues: previous.createdIssues,
            earlierIssueNumbers: previous.issueNumbers,
            referencedPullRequests: referencedPullRequests(in: appended, dropFirst: false),
            earlierReferencedPullRequests: previous.referencedPullRequests,
            earlierContext: previous.context,
            previous: previous
        )
        return summary.flatMap { $0.cwd == previous.cwd ? ($0, next) : nil }
    }

    static func summary(id: String, folder: String, modified: Date, head: [Record], tail: [Record], earlierPrompt: Date? = nil, earlierOutput: Date? = nil, earlierBranches: [String] = [], earlierPullRequests: [PullRequestLink] = [], earlierIssueRefs: [IssueRef] = [], createdIssues: [IssueRef] = [], earlierCreatedIssues: [IssueRef] = [], earlierIssueNumbers: [Int] = [], referencedPullRequests: [PullRequestLink] = [], earlierReferencedPullRequests: [PullRequestLink] = [], earlierContext: SessionContext? = nil, previous: SessionSummary? = nil) -> SessionSummary? {
        let relocated = tail.last { $0.relocatedCwd != nil }?.relocatedCwd
        let worktreeState = tail.lastIndex { $0.type == "worktree-state" }
        let entered = tail.last { $0.worktreeSession != nil }?.worktreeSession
        let originalCwd = entered.map(\.originalCwd) ?? previous?.originalCwd
        let worktree = worktreeState.flatMap { index in tail[index].worktreeSession?.worktreePath ?? tail[(index + 1)...].first { $0.cwd != nil }?.cwd ?? originalCwd }
        let slug = { (path: String) in String(decoding: path.utf16.map { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) ? $0 : 45 }, as: UTF16.self) }
        let inFolder = (tail.reversed() + head.reversed()).lazy.compactMap(\.cwd).first { cwd in
            slug(cwd) == folder || RepositoryRoot.worktree(containing: cwd).map { [$0.identity, "/private" + $0.identity].contains { slug($0) == folder } } == true
        }
        guard let cwd = relocated ?? worktree ?? inFolder ?? previous?.cwd ?? head.first(where: { $0.cwd != nil })?.cwd ?? tail.first(where: { $0.cwd != nil })?.cwd else { return nil }

        let titleKeys: [KeyPath<Record, String?>] = [\.customTitle, \.aiTitle, \.summary, \.agentName]
        let recordedTitle = titleKeys.lazy.compactMap { key in tail.last { $0[keyPath: key] != nil }?[keyPath: key] }.first { !Handoff.startsWithBlock($0) }
        guard let title = recordedTitle ?? previous?.title ?? head.lazy.compactMap(\.promptText).first.map(Handoff.message(in:)) else { return nil }

        let oneLine = title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let branch = tail.last { $0.gitBranch != nil }?.gitBranch ?? previous?.branch
        let continuedAt = tail.lastIndex { $0.continuedInSessionId != nil }
        let continuedIn = continuedAt.flatMap { index in tail[index...].contains(where: \.isConversation) ? nil : tail[index].continuedInSessionId }
            ?? previous.flatMap { tail.contains(where: \.isConversation) ? nil : $0.continuedIn }
        let reply = tail.lastIndex { record in
            let usage = record.message?.usage
            return record.type == "assistant" && record.isSidechain != true && record.message?.model.map { $0 != "<synthetic>" } == true
                && (usage?.input ?? 0) + (usage?.cacheRead ?? 0) + (usage?.cacheWrite ?? 0) > 0
        }
        let compaction = tail.lastIndex { $0.subtype == "compact_boundary" && $0.isSidechain != true }
        let context: SessionContext? = if let compaction, compaction > reply ?? -1 {
            nil
        } else if let reply, let message = tail[reply].message, let model = message.model {
            SessionContext(model: model, tokens: (message.usage?.input ?? 0) + (message.usage?.cacheRead ?? 0) + (message.usage?.cacheWrite ?? 0))
        } else {
            earlierContext
        }
        let recordedBranches = tail.reversed().compactMap(\.gitBranch) + earlierBranches + head.reversed().compactMap(\.gitBranch)
        let prompted = lastPrompt(in: tail) ?? earlierPrompt ?? lastPrompt(in: head) ?? head.lazy.compactMap(\.date).first ?? modified
        let lastTurn = tail.last(where: \.isConversation)
        let turnError = lastTurn.map { $0.isApiErrorMessage == true ? apiError(in: $0) : nil } ?? previous?.turnError
        let question = lastTurn.map { $0.type == "assistant" && $0.isApiErrorMessage != true ? $0.message?.content.last(where: { $0.type == "text" })?.text.flatMap(SessionRecap.question) : nil } ?? previous?.question
        return SessionSummary(
            id: id,
            cwd: cwd,
            title: String(oneLine.prefix(maxTitleLength)),
            lastActivity: lastConversation(in: tail) ?? previous?.lastActivity ?? lastConversation(in: head) ?? modified,
            lastPrompt: prompted,
            lastTypedPrompt: tail.last { $0.typedPrompt != nil && $0.timestamp != nil }?.date ?? previous?.lastTypedPrompt,
            lastOutput: lastOutput(in: tail) ?? earlierOutput ?? lastOutput(in: head) ?? prompted,
            branch: branch == "HEAD" || branch?.isEmpty == true ? nil : branch,
            branches: recordedBranches.reduce(into: []) { branches, branch in
                if branch != "HEAD", !branch.isEmpty, !branches.contains(branch) { branches.append(branch) }
            },
            pullRequests: (tail.reversed().compactMap(\.pullRequestLink) + earlierPullRequests + head.reversed().compactMap(\.pullRequestLink)).reduce(into: []) { links, link in
                if !links.contains(link) { links.append(link) }
            },
            issueRefs: (head.compactMap(\.typedPrompt) + tail.compactMap(\.typedPrompt)).flatMap(IssueRef.typed).reduce(into: earlierIssueRefs) { refs, ref in
                if !refs.contains(ref) { refs.append(ref) }
            },
            createdIssues: createdIssues.reduce(into: earlierCreatedIssues) { refs, ref in
                if !refs.contains(ref) { refs.append(ref) }
            },
            issueNumbers: (head.compactMap(\.typedPrompt) + tail.compactMap(\.typedPrompt)).flatMap(IssueRef.shortNumbers).reduce(into: earlierIssueNumbers) { numbers, number in
                if !numbers.contains(number) { numbers.append(number) }
            },
            referencedPullRequests: referencedPullRequests.reduce(into: earlierReferencedPullRequests) { links, link in
                if !links.contains(link) { links.append(link) }
            },
            continuedIn: continuedIn,
            originalCwd: originalCwd,
            context: context,
            recap: SessionRecap.line(in: tail) ?? previous?.recap,
            entrypoint: head.lazy.compactMap(\.entrypoint).first ?? previous?.entrypoint,
            titleIsDerived: recordedTitle == nil && previous?.titleIsDerived ?? true,
            turnError: turnError,
            question: question
        )
    }

    static func apiError(in record: Record) -> String {
        let text = record.message?.content.lazy.compactMap(\.text).first { $0.contains(/\S/) } ?? ""
        let line = text.split(whereSeparator: \.isNewline).first.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") } ?? ""
        let detail = line.replacing(/^API Error:\s*/, with: "").replacing(/\s\u{B7}\s/, with: ", ")
        let message = detail.firstMatch(of: /"message"\s*:\s*"([^"]+)"/).map { String($0.1) } ?? ""
        let short = detail.firstRange(of: "{").map { brace in
            [detail[..<brace.lowerBound].trimmingCharacters(in: .whitespaces), message].filter { !$0.isEmpty }.joined(separator: " ")
        } ?? detail
        guard !short.isEmpty else { return "API error" }

        return String((line.hasPrefix("API Error") ? "API error. \(short)" : short).prefix(SessionRecap.maxLength))
    }

    static func tail(of handle: FileHandle, size: Int) -> (offset: Int, firstLineEnd: Int, records: [Record], createdIssues: [IssueRef], referencedPullRequests: [PullRequestLink])? {
        var window = tailBytes
        while true {
            let offset = max(0, size - window)
            guard (try? handle.seek(toOffset: UInt64(offset))) != nil else { return nil }

            let data = (try? handle.readToEnd()) ?? Data()
            let records = records(in: data, dropFirst: offset > 0, dropLast: false)
            let hasTitle = records.contains { $0.customTitle != nil || $0.aiTitle != nil || $0.summary != nil || $0.agentName != nil }
            if offset == 0 || window >= maxTailBytes || hasTitle && lastConversation(in: records) != nil {
                let newline = data.withUnsafeBytes { buffer in buffer.baseAddress.flatMap { base in memchr(base, 0x0A, buffer.count).map { base.distance(to: $0) } } }
                return (offset, offset + (newline ?? 0), records, createdIssues(in: data, dropFirst: offset > 0), referencedPullRequests(in: data, dropFirst: offset > 0))
            }
            window *= 2
        }
    }

    static func lastConversation(in records: [Record]) -> Date? {
        records.last { $0.isConversation && $0.timestamp != nil }?.date
    }

    static func lastOutput(in records: [Record]) -> Date? {
        records.last { $0.type == "assistant" && $0.isSidechain != true && $0.timestamp != nil }?.date
    }

    static func lastPrompt(in records: [Record]) -> Date? {
        records.last { ($0.typedPrompt != nil || $0.isQueuedPrompt) && $0.timestamp != nil }?.date
    }

    static func lastPrompt(in handle: FileHandle, before end: Int, floor: Int) -> Date? {
        let decoder = JSONDecoder()
        var end = end
        var carry = Data()
        while end > floor {
            let start = max(floor, end - tailBytes)
            guard (try? handle.seek(toOffset: UInt64(start))) != nil, let chunk = try? handle.read(upToCount: end - start) else { return nil }

            let lines = (chunk + carry).split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
            carry = start > floor ? Data(lines.first ?? Data()) : Data()
            let candidates = lines.dropFirst(start > floor ? 1 : 0).filter { line in
                line.range(of: Data(#""type":"queued_command""#.utf8)) != nil
                    || line.range(of: Data(#""type":"user""#.utf8)) != nil
                    && line.range(of: Data(#""type":"tool_result""#.utf8)) == nil
                    && line.range(of: Data(#""isCompactSummary":true"#.utf8)) == nil
            }
            if let date = lastPrompt(in: candidates.compactMap { try? decoder.decode(Record.self, from: Data($0)) }) { return date }
            end = start
        }
        return nil
    }

    static func records(in data: Data, dropFirst: Bool, dropLast: Bool) -> [Record] {
        let decoder = JSONDecoder()
        return data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return [] }

            var lines: [UnsafeRawBufferPointer] = []
            var start = 0
            while start < buffer.count {
                let end = memchr(base + start, 0x0A, buffer.count - start).map { base.distance(to: $0) } ?? buffer.count
                if end > start { lines.append(UnsafeRawBufferPointer(rebasing: buffer[start..<end])) }
                start = end + 1
            }
            return lines.dropFirst(dropFirst ? 1 : 0).dropLast(dropLast ? 1 : 0).compactMap { line in
                let has = { (pattern: StaticString) in memmem(line.baseAddress, line.count, pattern.utf8Start, pattern.utf8CodeUnitCount) != nil }
                guard !line.starts(with: #"{"type":"api-request"#.utf8), !has(#""type":"tool_result""#), !has(#""type":"attachment""#) || has(#""type":"queued_command""#) else { return nil }

                return try? decoder.decode(Record.self, from: Data(line))
            }
        }
    }
}

struct Record: Decodable {
    struct Message: Decodable {
        struct Block: Decodable {
            let type: String
            let text: String?
            let thinking: String?
            let signature: String?
        }

        struct Usage: Decodable {
            let input: Int?
            let output: Int?
            let cacheRead: Int?
            let cacheWrite: Int?

            enum CodingKeys: String, CodingKey {
                case input = "input_tokens", output = "output_tokens", cacheRead = "cache_read_input_tokens", cacheWrite = "cache_creation_input_tokens"
            }
        }

        let content: [Block]
        let id: String?
        let model: String?
        let usage: Usage?

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try? container.decode(String.self, forKey: .id)
            model = try? container.decode(String.self, forKey: .model)
            usage = try? container.decode(Usage.self, forKey: .usage)
            if let text = try? container.decode(String.self, forKey: .content) {
                content = [Block(type: "text", text: text, thinking: nil, signature: nil)]
            } else {
                content = (try? container.decode([Block].self, forKey: .content)) ?? []
            }
        }

        enum CodingKeys: String, CodingKey { case content, id, model, usage }
    }

    let type: String?
    let subtype: String?
    let cwd: String?
    let entrypoint: String?
    let relocatedCwd: String?
    let worktreeSession: WorktreeSession?
    let continuedInSessionId: String?
    let gitBranch: String?
    let prRepository: String?
    let prNumber: Int?
    let timestamp: String?
    let customTitle: String?
    let aiTitle: String?
    let agentName: String?
    let summary: String?
    let isMeta: Bool?
    let isSidechain: Bool?
    let isCompactSummary: Bool?
    let isApiErrorMessage: Bool?
    let origin: Origin?
    let message: Message?
    let attachment: Attachment?
    let operation: String?
    let content: String?

    struct Origin: Decodable {
        let kind: String?
    }

    struct WorktreeSession: Decodable {
        let originalCwd: String?
        let worktreePath: String?
    }

    struct Attachment: Decodable {
        let type: String?
        let commandMode: String?
        let origin: Origin?
        let humanTurn: Bool?
    }

    var date: Date? {
        timestamp.flatMap { try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse($0) }
    }

    var pullRequestLink: PullRequestLink? {
        guard type == "pr-link", let prRepository, let prNumber else { return nil }

        return PullRequestLink(repository: prRepository, number: prNumber)
    }

    var isConversation: Bool {
        (type == "assistant" && isSidechain != true) || promptText != nil || isQueuedPrompt
    }

    var isQueuedPrompt: Bool {
        type == "attachment" && isSidechain != true && attachment?.type == "queued_command" && attachment?.commandMode == "prompt"
            && (attachment?.origin?.kind == "human" || attachment?.humanTurn == true)
    }

    var typedPrompt: String? { typedPrompt(includingSidechain: false) }

    var promptText: String? { promptText(includingSidechain: false) }

    func typedPrompt(includingSidechain: Bool) -> String? {
        origin.map { $0.kind == "human" } ?? true && isCompactSummary != true ? promptText(includingSidechain: includingSidechain) : nil
    }

    func promptText(includingSidechain: Bool) -> String? {
        guard type == "user", isMeta != true, includingSidechain || isSidechain != true, let blocks = message?.content else { return nil }

        let texts = blocks.compactMap { block -> String? in
            guard block.type == "text", let text = block.text,
                  text.trimmingCharacters(in: .whitespacesAndNewlines).wholeMatch(of: /(?s)<system-reminder>(?:(?!<\/system-reminder>).)*<\/system-reminder>/) == nil
            else { return nil }

            return text
        }
        let text = PromptTextPart.tidied(PromptTextPart.join(texts))
        guard !text.contains("<command-name>"), !text.contains("<local-command"), !text.contains("<bash-stdout>"), !text.hasPrefix("Caveat:") else { return nil }

        let message = Handoff.message(in: text)
        let stripped = (message.isEmpty ? text : message).replacing(/<[^>]*>/, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? nil : stripped
    }
}
