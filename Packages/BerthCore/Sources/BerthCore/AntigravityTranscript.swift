import Foundation

struct AntigravityTranscript: Equatable, Sendable {
    let url: URL
    let modified: Date
    let size: Int

    init?(_ url: URL) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let modified = attributes[.modificationDate] as? Date, let size = (attributes[.size] as? NSNumber)?.intValue
        else { return nil }

        self.url = url
        self.modified = modified
        self.size = size
    }

    struct Step: Decodable {
        struct ToolCall: Decodable {
            let name: String?
            let args: AntigravityArguments?

            var displayName: String {
                switch name {
                case "run_command": "Bash"
                case "read_file": "Read"
                case "edit_file": "Edit"
                case "write_file": "Write"
                case "search_web": "WebSearch"
                case "update_steps": "TodoWrite"
                case "schedule": "ScheduleWakeup"
                default: name ?? "Tool call"
                }
            }
        }

        let index: Int?
        let type: String
        let content: String?
        let toolCalls: [ToolCall]?
        let status: String?
        let error: String?
        let thinking: String?
        let createdAt: String?
        let model: String?
        let inputTokens: Int?
        let outputTokens: Int?
        let cacheReadTokens: Int?

        enum CodingKeys: String, CodingKey {
            case type, content, status, error, thinking, model
            case index = "step_index"
            case inputTokens = "input_tokens"
            case outputTokens = "output_tokens"
            case cacheReadTokens = "cache_read_tokens"
            case toolCalls = "tool_calls"
            case createdAt = "created_at"
        }

        var context: SessionContext? {
            guard type == "PLANNER_RESPONSE", let model, !model.isEmpty else { return nil }

            return SessionContext(model: model, tokens: (inputTokens ?? 0) + (cacheReadTokens ?? 0), window: AntigravityModels.window(for: model))
        }

        var prompt: String? {
            guard let content, let open = content.range(of: "<USER_REQUEST>"),
                  let close = content.range(of: "</USER_REQUEST>", range: open.upperBound..<content.endIndex)
            else { return nil }

            let text = content[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }

        var endsTurn: Bool {
            if type == "GENERIC" {
                return status == "CANCELED" || status == "ERROR" && error?.contains("user denied permission") == true
            }

            return type == "PLANNER_RESPONSE" && (status == "CANCELED" || content?.isEmpty == false && toolCalls?.isEmpty != false)
        }

        var result: (text: String, isError: Bool) {
            if status == "CANCELED" { return ("Canceled", true) }

            let content = content ?? ""
            let headers = content.prefixMatch(of: /(?:Created At:[^\r\n]*\R)?(?:Completed At:[^\r\n]*\R)?/)
            let body = content[(headers?.range.upperBound ?? content.startIndex)...]
            if status == "ERROR" { return (error ?? String(body), true) }

            guard status != "RUNNING", let exit = body.prefixMatch(of: /Command exited with code (-?[0-9]+)\.(?:\R|$)/),
                  let code = Int(exit.1)
            else { return (String(body), false) }

            let remainder = body[exit.range.upperBound...]
            let output = remainder.prefixMatch(of: /\R*Command output:(?:\R|$)/).map { String(remainder[$0.range.upperBound...]) } ?? ""
            if code == 0 { return (output, false) }

            return (output.isEmpty ? "Exit code \(code)" : "Exit code \(code)\n\(output)", true)
        }
    }

    // A database error after the last transcript step is repeated by every read until agy writes another step, so consumers drop error replies they already hold
    static func read(_ url: URL, after offset: Int?, queue: [String]) -> TranscriptTail.Chunk? {
        let failures = AntigravityErrors.database(forTranscript: url).map(AntigravityErrors.failures) ?? []
        return read(url, after: offset, queue: queue, failures: failures)
    }

    static func read(_ url: URL, after offset: Int?, queue: [String], failures: [AntigravityErrors.Failure]) -> TranscriptTail.Chunk? {
        TranscriptTail.readWindow(url, after: offset) { data, dropFirst, start, continuation in
            let newline = UInt8(ascii: "\n")
            let consumed = data.lastIndex(of: newline).map { data.distance(from: data.startIndex, to: $0) + 1 } ?? 0
            let lines = data.prefix(consumed).split(separator: newline, omittingEmptySubsequences: false).dropFirst(dropFirst ? 1 : 0)
            let parsed = Self.entries(in: lines, failures: failures)
            let last = parsed.lastIndex ?? (continuation && !failures.isEmpty ? Self(url)?.lastIndex() : nil)
            let trailing = failures.filter { $0.index > last ?? -1 }.map(Self.entry)
            return TranscriptTail.Chunk(entries: parsed.entries + trailing, end: start + consumed, isContinuation: continuation, queue: queue, imageLines: [:], isTurnOpen: nil, start: TranscriptTail.loadedStart(of: data, dropFirst: dropFirst, windowStart: start))
        }
    }

    static func readEarlier(_ url: URL, before: Int, maxBytes: Int) -> TranscriptTail.Chunk? {
        let failures = AntigravityErrors.database(forTranscript: url).map(AntigravityErrors.failures) ?? []
        return TranscriptTail.readEarlier(url, before: before, maxBytes: maxBytes, boundary: nil) { data, start in
            let lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
            return TranscriptTail.Chunk(entries: Self.entries(in: lines[...], failures: failures).entries, end: before, isContinuation: false, queue: [], imageLines: [:], isTurnOpen: nil, start: start)
        }
    }

    static let searchKeywords = ["USER_INPUT", "PLANNER_RESPONSE"].map { Array($0.utf8) }

    static func scan(_ url: URL, _ offset: UInt64, _ budget: Int, _ cursor: String?) -> TranscriptSearchIndex.Scan {
        let decoder = JSONDecoder()
        let dateFormat = Date.ISO8601FormatStyle()
        let isCandidate = { (line: UnsafeRawBufferPointer) in searchKeywords.contains { memmem(line.baseAddress, line.count, $0, $0.count) != nil } }
        return TranscriptSearchIndex.scanLines(url, from: offset, budget: budget, cursor: cursor, isCandidate: isCandidate) { line, _ in
            var scan = TranscriptSearchIndex.Scan(offset: 0)
            guard let step = try? decoder.decode(Step.self, from: line) else { return scan }

            let date = step.createdAt.flatMap { try? dateFormat.parse($0) }
            if step.type == "USER_INPUT", let text = step.prompt {
                scan.messages = [text]
                scan.activity.prompts = date.map { [$0] } ?? []
            }
            guard step.type == "PLANNER_RESPONSE" else { return scan }

            scan.messages = [step.content ?? ""]
            if let date, step.inputTokens != nil || step.outputTokens != nil {
                scan.activity.replies = [SessionActivity.Reply(date: date, tokens: TokenUsage(input: step.inputTokens ?? 0, output: step.outputTokens ?? 0, cacheRead: step.cacheReadTokens ?? 0))]
            }
            return scan
        }
    }

    private static func entries(in lines: ArraySlice<Data>, failures: [AntigravityErrors.Failure] = [], textLimit: Int = TranscriptTail.maxText) -> (entries: [RemoteEntry], lastIndex: Int?) {
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let dateFormat = Date.ISO8601FormatStyle()
        var entries: [RemoteEntry] = []
        var timers = Set<String>()
        var lastIndex: Int?
        var failures = failures[...]
        for line in lines where !line.isEmpty {
            guard let step = try? decoder.decode(Step.self, from: line), let index = step.index, index >= 0 else { continue }

            failures = failures.drop { $0.index <= lastIndex ?? index }
            while let failure = failures.first, failure.index < index {
                entries.append(entry(failure))
                failures = failures.dropFirst()
            }
            lastIndex = index
            let id = "step-\(index)"
            let date = step.createdAt.flatMap { try? dateFormat.parse($0) }
            switch step.type {
            case "USER_INPUT":
                guard let text = step.prompt else { continue }

                entries.append(RemoteEntry(id: id, kind: .prompt, text: TranscriptTail.cappedProse(text), date: date))

            case "PLANNER_RESPONSE":
                if let text = step.content, !text.allSatisfy(\.isWhitespace) {
                    entries.append(RemoteEntry(id: id, kind: .reply, text: TranscriptTail.cappedProse(text), date: date))
                }
                let calls = step.toolCalls ?? []
                guard index <= Int.max - calls.count else { continue }

                for (offset, call) in calls.enumerated() {
                    let toolID = "step-\(index + 1 + offset)"
                    if call.name == "schedule" { timers.insert(toolID) }
                    entries.append(toolUse(call, toolID: toolID, date: date, encoder: encoder, textLimit: textLimit))
                }

            case "GENERIC":
                let result = timers.contains(id) ? (text: "", isError: false) : step.result
                var entry = RemoteEntry(id: id, kind: .toolResult, text: String(result.text.prefix(textLimit)), toolID: id, isError: result.isError, date: date)
                entry.markCut(full: result.text, limit: textLimit)
                entries.append(entry)

            case "SYSTEM_MESSAGE":
                guard let text = notice(in: step.content ?? "") else { continue }

                entries.append(RemoteEntry(id: id, kind: .toolResult, text: text, name: "notice", command: "info", date: date))

            case "ERROR_MESSAGE":
                let text = (step.error ?? step.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                entries.append(RemoteEntry(id: id, kind: .reply, text: TranscriptTail.cappedProse(text.isEmpty ? AntigravityErrors.fallbackMessage : text), isError: true, date: date))

            default:
                continue
            }
        }
        return (entries, lastIndex)
    }

    private static func entry(_ failure: AntigravityErrors.Failure) -> RemoteEntry {
        RemoteEntry(id: "step-\(failure.index)", kind: .reply, text: failure.message, isError: true)
    }

    // Real system messages over this length are injected instructions, not events the user needs to see.
    private static let maxNoticeLength = 300

    // agy wraps what it tells the model as "The following is a <SYSTEM_MESSAGE> …" around "[Message] timestamp=… sender=… priority=… content=<body>"
    static func notice(in content: String) -> String? {
        let unwrapped = content.replacing(/<\/?SYSTEM_MESSAGE>/, with: "")
        let header = unwrapped.firstMatch(of: /\[Message\][^\n]*?\ssender=(\S+)[^\n]*?\scontent=/)
        let body = header.map { String(unwrapped[$0.range.upperBound...]) } ?? unwrapped
        let text = body.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty, text.count <= maxNoticeLength else { return nil }

        let isWakeUp = header.map { $0.1.contains("/task-") } == true && !text.hasPrefix("Task id ")
        return isWakeUp ? "Woke up for “\(text)”" : text
    }

    private static func toolUse(_ call: Step.ToolCall, toolID: String, date: Date?, encoder: JSONEncoder, textLimit: Int) -> RemoteEntry {
        let id = "\(toolID)-use"
        let values = call.args?.strings ?? [:]
        let edits = call.args?.edits ?? []
        let name = String(call.displayName.prefix(TranscriptTail.maxText))
        switch call.name {
        case "run_command":
            let command = values["CommandLine"] ?? ""
            let raw = String(decoding: (try? encoder.encode(["command": command])) ?? Data(), as: UTF8.self)
            let detail = values["toolSummary"].map { String($0.prefix(TranscriptTail.maxDetail)) }
            var entry = RemoteEntry(id: id, kind: .toolUse, text: String(raw.prefix(TranscriptTail.maxText)), toolID: toolID, name: name, command: String(command.prefix(textLimit)), date: date, detail: detail)
            entry.markCut(full: command, limit: textLimit)
            return entry

        case "read_file", "edit_file", "write_file":
            let path = values["Path"].map { String($0.prefix(TranscriptTail.maxText)) }
            let targets = values["Target"].map { [$0] } ?? edits.compactMap(\.target)
            let replacements = values["Replacement"].map { [$0] } ?? edits.compactMap(\.replacement)
            let old = call.name == "edit_file" && !targets.isEmpty ? targets.joined(separator: "\n") : nil
            let new = call.name == "edit_file" ? (replacements.isEmpty ? nil : replacements.joined(separator: "\n")) : call.name == "write_file" ? values["Content"] : nil
            var entry = RemoteEntry(id: id, kind: .toolUse, text: "", toolID: toolID, name: name, filePath: path, oldText: old.map { String($0.prefix(textLimit)) }, newText: new.map { String($0.prefix(textLimit)) }, date: date)
            if let longest = [new, old].compactMap(\.self).max(by: { $0.count < $1.count }) { entry.markCut(full: longest, limit: textLimit) }
            return entry

        case "update_steps":
            let raw = String(decoding: (try? encoder.encode(["steps": call.args?.steps ?? []])) ?? Data(), as: UTF8.self)
            return RemoteEntry(id: id, kind: .toolUse, text: String(raw.prefix(TranscriptTail.maxText)), toolID: toolID, name: name, date: date)

        case "schedule":
            let detail = [call.args?.durationSeconds.map { "in \($0)s" }, values["Prompt"]].compactMap(\.self).joined(separator: " ")
            return RemoteEntry(id: id, kind: .toolUse, text: "", toolID: toolID, name: name, date: date, detail: detail.isEmpty ? nil : String(detail.prefix(TranscriptTail.maxDetail)))

        case "call_mcp_tool":
            let unquoted = { (key: String) in values[key]?.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) ?? "" }
            let tool = "mcp__\(unquoted("ServerName"))__\(unquoted("ToolName"))"
            let arguments = values["Arguments"] ?? ""
            let input = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? [String: Any] ?? [:]
            let raw = (try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? arguments
            return RemoteEntry(id: id, kind: .toolUse, text: String(raw.prefix(TranscriptTail.maxText)), toolID: toolID, name: String(tool.prefix(TranscriptTail.maxText)), date: date, detail: TranscriptTail.toolDetail(name: tool, input: input).map { String($0.prefix(TranscriptTail.maxDetail)) })

        default:
            let detail = call.name == "search_web" ? values["query"] : values.sorted { $0.key < $1.key }.first { !$0.value.allSatisfy(\.isWhitespace) }?.value
            return RemoteEntry(id: id, kind: .toolUse, text: "", toolID: toolID, name: name, date: date, detail: detail.map { String($0.prefix(TranscriptTail.maxDetail)) })
        }
    }

    static func toolOutput(of toolID: String, in transcript: URL) -> RemoteToolOutput? {
        guard let data = try? Data(contentsOf: transcript, options: .alwaysMapped) else { return nil }

        let lines = data.split(separator: UInt8(ascii: "\n")).map { Data($0) }
        let parsed = entries(in: lines[...], textLimit: .max).entries
        let use = parsed.last { $0.kind == .toolUse && $0.toolID == toolID }
        let result = parsed.last { $0.kind == .toolResult && $0.toolID == toolID }
        guard use != nil || result != nil else { return nil }

        return RemoteToolOutput(text: result?.text, oldText: use?.oldText, newText: use?.newText)
    }

    func firstPrompt() -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }

        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: Transcript.headBytes) else { return nil }

        let decoder = JSONDecoder()
        let lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        let complete = size > data.count ? lines.dropLast() : lines[...]
        return complete.lazy.compactMap { try? decoder.decode(Step.self, from: $0) }.first { $0.type == "USER_INPUT" }?.prompt
    }

    func lastContext() -> SessionContext? {
        let decoder = JSONDecoder()
        return completeTail().reversed().lazy.compactMap { try? decoder.decode(Step.self, from: $0).context }.first
    }

    func lastIndex() -> Int? {
        let decoder = JSONDecoder()
        return completeTail().reversed().lazy.compactMap { try? decoder.decode(Step.self, from: $0).index }.first
    }

    func lastOutput() -> Date? {
        let decoder = JSONDecoder()
        let step = completeTail().reversed().lazy.compactMap { try? decoder.decode(Step.self, from: $0) }.first { $0.type == "PLANNER_RESPONSE" || $0.endsTurn }
        return step?.createdAt.flatMap { try? Date.ISO8601FormatStyle().parse($0) }
    }

    func lastStepEndsTurn() -> Bool {
        let decoder = JSONDecoder()
        return completeTail().reversed().lazy.compactMap { try? decoder.decode(Step.self, from: $0) }.first?.endsTurn == true
    }

    func completeTail(byteCount: Int = Transcript.tailBytes) -> [Data] {
        guard size > 0, let handle = try? FileHandle(forReadingFrom: url) else { return [] }

        defer { try? handle.close() }
        let start = max(0, size - byteCount)
        let offset = max(0, start - 1)
        let newline = UInt8(ascii: "\n")
        guard (try? handle.seek(toOffset: UInt64(offset))) != nil,
              let data = try? handle.read(upToCount: size - offset),
              let lastNewline = data.lastIndex(of: newline)
        else { return [] }

        let first = start > 0 ? (data.firstIndex(of: newline) ?? lastNewline) + 1 : data.startIndex
        guard first < lastNewline else { return [] }

        return data[first..<lastNewline].split(separator: newline)
    }
}

struct AntigravityArguments: Decodable {
    struct Edit: Decodable {
        let target: String?
        let replacement: String?

        enum CodingKeys: String, CodingKey {
            case target = "Target", replacement = "Replacement"
        }
    }

    struct PlanStep: Codable {
        let title: String?
        let status: String?
    }

    enum CodingKeys: String, CodingKey {
        case edits = "Edits", steps, durationSeconds = "DurationSeconds"
    }

    let strings: [String: String]
    let edits: [Edit]
    let steps: [PlanStep]
    let durationSeconds: Int?

    init(from decoder: any Decoder) throws {
        strings = try CodexTranscript.Arguments(from: decoder).strings
        let container = try decoder.container(keyedBy: CodingKeys.self)
        edits = (try? container.decode([Edit].self, forKey: .edits)) ?? []
        steps = (try? container.decode([PlanStep].self, forKey: .steps)) ?? []
        durationSeconds = try? container.decode(Int.self, forKey: .durationSeconds)
    }
}
