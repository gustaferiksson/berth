import Foundation

public enum CodexTranscript {
    enum ToolSource {
        case calls, completedItems, live
    }

    static let commandField = #"\bcmd\s*:\s*"#
    static let execNames: Set<String> = ["exec_command", "shell", "shell_command", "container.exec"]

    struct Content: Decodable {
        let type: String?
        let text: String?
        let title: String?
        let url: String?
        let imageURL: String?
        let path: String?

        enum CodingKeys: String, CodingKey {
            case type, text, title, url, path
            case imageURL = "image_url"
        }
    }

    struct Strings: Decodable {
        let values: [String]

        init(from decoder: any Decoder) {
            values = (try? decoder.singleValueContainer().decode([String].self)) ?? []
        }
    }

    struct Usage: Decodable {
        let input: Int?
        let cached: Int?
        let output: Int?
        let total: Int?

        enum CodingKeys: String, CodingKey {
            case input = "input_tokens", cached = "cached_input_tokens", output = "output_tokens", total = "total_tokens"
        }
    }

    struct Info: Decodable {
        let last: Usage?
        let total: Usage?

        enum CodingKeys: String, CodingKey {
            case last = "last_token_usage", total = "total_token_usage"
        }
    }

    struct ReviewOutput: Decodable {
        struct Finding: Decodable {}

        let findings: [Finding]?
    }

    enum Output: Decodable {
        case text(String)
        case blocks([Content])
        case unrecognized

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                self = .text(text)
                return
            }
            self = (try? container.decode([Content].self)).map(Self.blocks) ?? .unrecognized
        }

        var text: String {
            switch self {
            case .unrecognized: ""
            case let .text(text): text
            case let .blocks(blocks): blocks.filter { $0.type == "input_text" }.compactMap(\.text).joined(separator: "\n")
            }
        }
    }

    struct Arguments: Decodable {
        struct Key: CodingKey {
            let stringValue: String
            let intValue: Int? = nil

            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue _: Int) { nil }
        }

        let strings: [String: String]

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: Key.self)
            strings = container.allKeys.reduce(into: [:]) { values, key in
                values[key.stringValue] = try? container.decode(String.self, forKey: key)
            }
        }
    }

    struct Change: Decodable {
        let type: String
        let content: String?
        let unifiedDiff: String?
        let movePath: String?

        enum CodingKeys: String, CodingKey {
            case type, content
            case unifiedDiff = "unified_diff", movePath = "move_path"
        }
    }

    struct Item: Decodable {
        let type: String
        let id: String?
        let kind: String?
        let agentThreadID: String?
        let agentPath: String?
        let content: [Content]?
        let command: [String]?
        let aggregatedOutput: String?
        let exitCode: Int?
        let status: String?
        let changes: [String: Change]?
        let stdout: String?
        let stderr: String?
        let path: String?
        let query: String?
        let results: [Content]?
        let revisedPrompt: String?

        enum CodingKeys: String, CodingKey {
            case type, id, kind, content, command, status, changes, stdout, stderr, path, query, results, revisedPrompt
            case agentThreadID = "agent_thread_id", agentPath = "agent_path"
            case aggregatedOutput = "aggregated_output", exitCode = "exit_code"
        }
    }

    struct Payload: Decodable {
        let type: String?
        let id: String?
        let callID: String?
        let message: String?
        let reason: String?
        let name: String?
        let arguments: String?
        let input: String?
        let output: Output?
        let item: Item?
        let changes: [String: Change]?
        let success: Bool?
        let stdout: String?
        let stderr: String?
        let query: String?
        let results: [Content]?
        let info: Info?
        let kind: String?
        let agentPath: String?
        let userFacingHint: String?
        let reviewOutput: ReviewOutput?
        let images: Strings?
        let localImages: Strings?
        let error: Failure?

        enum CodingKeys: String, CodingKey {
            case type, id, message, reason, name, arguments, input, output, item, changes, success, stdout, stderr, query, results, info, kind, images, error
            case callID = "call_id", agentPath = "agent_path", userFacingHint = "user_facing_hint", reviewOutput = "review_output", localImages = "local_images"
        }
    }

    struct Failure: Decodable {
        let message: String?
    }

    struct Record: Decodable {
        let timestamp: String
        let type: String
        let payload: Payload
    }

    private static func toolSource(_ url: URL) -> ToolSource {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .calls }

        let head = (try? handle.read(upToCount: CodexRollout.headBytes)) ?? Data()
        try? handle.close()
        return head.range(of: Data("item_completed".utf8)) != nil ? .completedItems : .calls
    }

    public static func read(_ url: URL, after offset: Int?, queue: [String]) -> TranscriptTail.Chunk? {
        read(url, after: offset, queue: queue, tools: toolSource(url))
    }

    static func read(_ url: URL, after offset: Int?, queue: [String], tools: ToolSource) -> TranscriptTail.Chunk? {
        TranscriptTail.readWindow(url, after: offset) { data, dropFirst, start, continuation in
            let consumed = data.lastIndex(of: UInt8(ascii: "\n")).map { data.distance(from: data.startIndex, to: $0) + 1 } ?? 0
            let lines = data.prefix(consumed).split(separator: UInt8(ascii: "\n")).dropFirst(dropFirst ? 1 : 0)
            let parsed = entries(in: lines.map { Data($0) }, tools: tools)
            return TranscriptTail.Chunk(entries: parsed.entries, end: start + consumed, isContinuation: continuation, queue: queue, imageLines: [:], isTurnOpen: parsed.isTurnOpen, start: TranscriptTail.loadedStart(of: data, dropFirst: dropFirst, windowStart: start))
        }
    }

    public static func readEarlier(_ url: URL, before: Int, maxBytes: Int) -> TranscriptTail.Chunk? {
        let tools = toolSource(url)
        return TranscriptTail.readEarlier(url, before: before, maxBytes: maxBytes, boundary: Data(#""type":"compacted""#.utf8)) { data, start in
            let lines = data.split(separator: UInt8(ascii: "\n")).filter { $0.count <= TranscriptActivity.maxLineBytes }.map { Data($0) }
            return TranscriptTail.Chunk(entries: entries(in: lines, tools: tools).entries, end: before, isContinuation: false, queue: [], imageLines: [:], start: start)
        }
    }

    public static func toolOutput(of toolID: String, in transcript: URL) -> RemoteToolOutput? {
        guard !toolID.isEmpty, !toolID.contains(where: { $0 == "\"" || $0 == "\\" }), let data = try? Data(contentsOf: transcript, options: .alwaysMapped) else { return nil }

        let itemsEra = data.prefix(CodexRollout.headBytes).range(of: Data("item_completed".utf8)) != nil
        let needles = [toolID, toolID.replacing(/-\d+$/, with: "")].map { Data($0.utf8) }
        let lines = data.split(separator: UInt8(ascii: "\n")).filter { line in needles.contains { line.range(of: $0) != nil } }.map { Data($0) }
        let parsed = entries(in: lines, tools: itemsEra ? .completedItems : .calls, textLimit: .max).entries
        let use = parsed.last { $0.kind == .toolUse && $0.toolID == toolID }
        let result = parsed.last { $0.kind == .toolResult && $0.toolID == toolID }
        guard use != nil || result != nil else { return nil }

        return RemoteToolOutput(text: result?.text, oldText: use?.oldText, newText: use?.newText)
    }

    static func scriptStrings(_ input: String, after prefix: String, decoder: JSONDecoder) -> [String] {
        let pattern = prefix + #"("(?:\\.|[^"\\])*")"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }

        return regex.matches(in: input, range: NSRange(input.startIndex..., in: input)).compactMap { match in
            guard let range = Range(match.range(at: 1), in: input) else { return nil }

            return try? decoder.decode(String.self, from: Data(input[range].utf8))
        }
    }

    static let searchKeywords = ["user_message", "agent_message", "UserMessage", "AgentMessage", "token_count"].map { Array($0.utf8) }

    public static func scan(_ url: URL, _ offset: UInt64, _ budget: Int, _ cursor: String?) -> TranscriptSearchIndex.Scan {
        let decoder = JSONDecoder()
        let isCandidate = { (line: UnsafeRawBufferPointer) in searchKeywords.contains { memmem(line.baseAddress, line.count, $0, $0.count) != nil } }
        return TranscriptSearchIndex.scanLines(url, from: offset, budget: budget, cursor: cursor, isCandidate: isCandidate) { line, cursor in
            var scan = TranscriptSearchIndex.Scan(offset: 0)
            guard let record = try? decoder.decode(Record.self, from: line), record.type == "event_msg", let date = CodexRollout.date(record.timestamp) else { return scan }

            let payload = record.payload
            if payload.type == "token_count" {
                guard let usage = payload.info?.last, let total = payload.info?.total?.total.map(String.init), total != cursor else { return scan }

                cursor = total
                scan.activity.replies = [SessionActivity.Reply(date: date, tokens: TokenUsage(input: max(0, (usage.input ?? 0) - (usage.cached ?? 0)), output: usage.output ?? 0, cacheRead: usage.cached ?? 0))]
                return scan
            }
            let isPrompt = payload.type == "user_message" || payload.type == "item_completed" && payload.item?.type == "UserMessage"
            let isReply = payload.type == "agent_message" || payload.type == "item_completed" && payload.item?.type == "AgentMessage"
            guard isPrompt || isReply else { return scan }

            scan.messages = [payload.type == "item_completed" ? (payload.item?.content ?? []).filter { isReply || $0.type == "text" }.compactMap(\.text).joined(separator: "\n") : payload.message ?? ""]
            if isPrompt { scan.activity.prompts = [date] }
            return scan
        }
    }

    static func notice(for payload: Payload, id: String, date: Date?) -> RemoteEntry? {
        let fields: (kind: String, text: String, detail: String?)? = if payload.type == "entered_review_mode" {
            ("info", payload.userFacingHint ?? "Review started", nil)
        } else if payload.type == "exited_review_mode" {
            ("info", "Review finished", payload.reviewOutput?.findings.map { "\($0.count) findings" })
        } else if payload.type == "sub_agent_activity" {
            ("task", payload.agentPath ?? "Subagent", payload.kind)
        } else {
            nil
        }
        guard let (kind, text, detail) = fields else { return nil }

        let oneLine = { (text: String, limit: Int) in String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit)) }
        return RemoteEntry(id: id, kind: .toolResult, text: oneLine(text, TranscriptTail.maxText), name: "notice", command: kind, date: date, detail: detail.map { oneLine($0, TranscriptTail.maxDetail) })
    }

    static func promptImageSources(_ payload: Payload) -> [String] {
        if payload.type == "item_completed" {
            return (payload.item?.content ?? []).filter { $0.type == "local_image" || $0.type == "input_image" }.compactMap { $0.path ?? $0.imageURL }
        }

        return (payload.localImages?.values ?? []) + (payload.images?.values ?? [])
    }

    static func imageData(_ source: String) -> Data? {
        if source.hasPrefix("data:") { return source.firstIndex(of: ",").flatMap { Data(base64Encoded: String(source[source.index(after: $0)...])) } }

        let url = URL(string: source).flatMap { $0.isFileURL ? $0 : nil } ?? URL(filePath: source)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
        guard TranscriptImages.isImagePath(url.path), let size, size <= RemoteImagesFeature.maxSourceBytes else { return nil }

        return try? Data(contentsOf: url)
    }

    public static func image(id: String, variant: RemoteImageVariant, in transcript: URL, line _: Range<Int>?) -> Data? {
        guard let hash = id.lastIndex(of: "#"), !id.contains(where: { $0 == "\"" || $0 == "\\" }),
              let data = try? Data(contentsOf: transcript, options: .alwaysMapped)
        else { return nil }

        let owner = String(id[..<hash])
        let suffix = String(id[id.index(after: hash)...])
        let source: Data?
        if suffix == "file" {
            let path = TranscriptImages.line(containing: [#""id":"\#(owner)""#, "ImageView"], in: data).flatMap { (($0["payload"] as? [String: Any])?["item"] as? [String: Any])?["path"] as? String }
            source = path.flatMap(imageData) ?? carried(viewedBy: owner, in: data)
        } else {
            let blocks = TranscriptImages.line(containing: [#""call_id":"\#(owner)""#, "input_image"], in: data).flatMap { ($0["payload"] as? [String: Any])?["output"] as? [[String: Any]] } ?? []
            let images = blocks.filter { $0["type"] as? String == "input_image" }
            source = Int(suffix).flatMap { images.indices.contains($0) ? images[$0]["image_url"] as? String : nil }.flatMap(imageData)
        }
        return source.flatMap { TranscriptImages.rendered($0, variant: variant) }
    }

    // A script's output holds the images it viewed, in the order it viewed them
    private static func carried(viewedBy owner: String, in data: Data) -> Data? {
        guard let hit = data.range(of: Data(#""id":"\#(owner)""#.utf8), options: .backwards) else { return nil }

        var laterViews = 0
        for line in data[hit.upperBound...].split(separator: UInt8(ascii: "\n"), maxSplits: 200).dropFirst().prefix(199) {
            if line.range(of: Data(#""ImageView""#.utf8)) != nil { laterViews += 1 }
            guard line.range(of: Data(#""input_image""#.utf8)) != nil, let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let output = (record["payload"] as? [String: Any])?["output"] as? [[String: Any]]
            else { continue }

            let images = output.filter { $0["type"] as? String == "input_image" }
            let index = images.count - 1 - laterViews
            return images.indices.contains(index) ? (images[index]["image_url"] as? String).flatMap(imageData) : nil
        }
        return nil
    }

    // A change's unified diff as hunks, so the row can show line numbers and context
    static func hunks(fromUnifiedDiff diff: String) -> [RemoteHunk]? {
        var hunks: [RemoteHunk] = []
        var current: (oldStart: Int, newStart: Int, lines: [String])?
        let finish = {
            if let current, !current.lines.isEmpty { hunks.append(RemoteHunk(oldStart: current.oldStart, newStart: current.newStart, lines: current.lines)) }
        }
        for line in diff.components(separatedBy: "\n") {
            if let header = line.firstMatch(of: /^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/), let oldStart = Int(header.1), let newStart = Int(header.2) {
                finish()
                current = (oldStart, newStart, [])
            } else if current != nil, let first = line.first, " +-".contains(first), !line.hasPrefix("--- "), !line.hasPrefix("+++ ") {
                current?.lines.append(String(line.prefix(TranscriptTail.maxText)))
            }
        }
        finish()
        return hunks.isEmpty ? nil : hunks
    }

    static func entries(in lines: [Data], tools: ToolSource, textLimit: Int = TranscriptTail.maxText) -> (entries: [RemoteEntry], isTurnOpen: Bool?) {
        let itemsEra = tools == .completedItems
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let skippedNames: Set = ["wait", "write_stdin", "sleep", "send_message", "wait_agent", "list_agents", "followup_task"]
        var entries: [RemoteEntry] = []
        var seenPrompts = Set<String>()
        var seenReplies = Set<String>()
        var isTurnOpen: Bool?
        var skippedCall: String?
        for line in lines {
            let previousSkippedCall = skippedCall
            skippedCall = nil
            guard let record = try? decoder.decode(Record.self, from: line) else { continue }

            let payload = record.payload
            let type = payload.type ?? ""
            let item = payload.item
            let date = CodexRollout.date(record.timestamp)
            let callID = payload.callID ?? item?.id ?? payload.id
            let id = callID ?? "\(record.timestamp)-0"
            if tools == .live, record.type == "event_msg" {
                if CodexRollout.turnEvents.contains(type) || type == "user_message" || item?.type == "UserMessage" {
                    entries.append(RemoteEntry(id: id, kind: .prompt, text: ""))
                }
                continue
            }
            if record.type == "event_msg" {
                if type == "task_started" {
                    isTurnOpen = true
                    seenPrompts.removeAll()
                    seenReplies.removeAll()
                }
                if type == "task_complete" || type == "turn_aborted" { isTurnOpen = false }
                if let message = payload.error?.message?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty, type == "task_complete" || type == "turn_aborted" {
                    entries.append(RemoteEntry(id: "\(record.timestamp)-error", kind: .reply, text: TranscriptTail.cappedProse(message), isError: true, date: date))
                }
                let kind: RemoteEntry.Kind? = switch type {
                case "user_message": .prompt
                case "agent_message": .reply
                case "turn_aborted" where payload.reason == "interrupted": .prompt
                case "item_completed" where item?.type == "UserMessage": .prompt
                case "item_completed" where item?.type == "AgentMessage": .reply
                default: nil
                }
                if let kind {
                    let text = type == "turn_aborted" ? "[Request interrupted by user]" : type == "item_completed" ? (item?.content ?? []).filter { kind == .reply || $0.type == "text" }.compactMap(\.text).joined(separator: "\n") : payload.message ?? ""
                    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }

                    if kind == .prompt {
                        guard !seenPrompts.contains(text) else { continue }

                        seenPrompts = [text]
                        seenReplies.removeAll()
                    } else {
                        guard seenReplies.insert(text).inserted else { continue }
                    }
                    let thumbnails = kind == .prompt ? promptImageSources(payload).prefix(TranscriptTail.maxImages).compactMap(imageData).compactMap(TranscriptTail.thumbnail) : []
                    entries.append(RemoteEntry(id: id, kind: kind, text: TranscriptTail.cappedProse(text), date: date, images: thumbnails.isEmpty ? nil : thumbnails, imageNumbers: thumbnails.isEmpty ? nil : Array(1...thumbnails.count)))
                    continue
                }
            }
            if record.type == "compacted" {
                entries.append(RemoteEntry(id: "\(record.timestamp)-compaction", kind: .toolResult, text: "", name: "compaction", date: date))
                continue
            }
            if record.type == "event_msg", let notice = notice(for: payload, id: "\(record.timestamp)-notice", date: date) {
                entries.append(notice)
                continue
            }
            if record.type == "event_msg", type == "item_completed", item?.type == "ImageView", let source = item?.path {
                let path = URL(string: source).flatMap { $0.isFileURL ? $0.path : nil } ?? source
                entries.append(RemoteEntry(id: "\(id)-use", kind: .toolUse, text: "", toolID: id, name: "ViewImage", filePath: String(path.prefix(TranscriptTail.maxText)), date: date))
                entries.append(RemoteEntry(id: "\(id)-result", kind: .toolResult, text: "", toolID: id, date: date, imageRefs: [RemoteImageRef(id: "\(id)#file", bytes: 0)]))
                continue
            }
            if record.type == "event_msg", type == "patch_apply_end" || type == "item_completed" && itemsEra && item?.type == "FileChange" {
                let changes = type == "patch_apply_end" ? payload.changes : item?.changes
                let success = type == "patch_apply_end" ? payload.success == true : item?.status == "completed"
                let stdout = type == "patch_apply_end" ? payload.stdout : item?.stdout
                let stderr = type == "patch_apply_end" ? payload.stderr : item?.stderr
                for (index, path) in (changes ?? [:]).keys.sorted().enumerated() {
                    guard let change = changes?[path] else { continue }

                    var old: [String] = []
                    var new: [String] = []
                    for line in (change.unifiedDiff ?? "").components(separatedBy: "\n") {
                        if line.hasPrefix("@@") || line.hasPrefix("\\ No newline") || line.hasPrefix("--- ") || line.hasPrefix("+++ ") { continue }
                        if line.hasPrefix(" ") && change.type != "delete" || line.hasPrefix("-") { old.append(String(line.dropFirst())) }
                        if line.hasPrefix(" ") || line.hasPrefix("+") { new.append(String(line.dropFirst())) }
                    }
                    let toolID = "\(callID ?? record.timestamp)-\(index)"
                    let oldFull = change.type == "add" ? nil : old.joined(separator: "\n")
                    let newFull = change.type == "add" ? change.content ?? "" : change.type == "delete" ? "" : new.joined(separator: "\n")
                    var use = RemoteEntry(id: callID == nil ? "\(record.timestamp)-\(index * 2)" : toolID, kind: .toolUse, text: "", toolID: toolID, name: change.type == "add" ? "Write" : "Edit", filePath: String(path.prefix(TranscriptTail.maxText)), oldText: oldFull.map { String($0.prefix(textLimit)) }, newText: String(newFull.prefix(textLimit)), date: date, detail: change.movePath.map { String("moved to \($0)".prefix(TranscriptTail.maxDetail)) })
                    use.markCut(full: [newFull, oldFull ?? ""].max { $0.count < $1.count } ?? "", limit: textLimit)
                    let output = success ? stdout ?? "" : stderr.flatMap { $0.isEmpty ? nil : $0 } ?? "Failed"
                    var result = RemoteEntry(id: callID == nil ? "\(record.timestamp)-\(index * 2 + 1)" : "\(toolID)-result", kind: .toolResult, text: String(output.prefix(textLimit)), toolID: toolID, isError: !success, date: date)
                    result.markCut(full: output, limit: textLimit)
                    if success, change.type == "update" { result.hunks = change.unifiedDiff.flatMap(hunks(fromUnifiedDiff:)) }
                    entries += [use, result]
                }
                continue
            }
            if record.type == "event_msg", type == "item_completed", itemsEra, item?.type == "CommandExecution", let item {
                let command = item.command ?? []
                let text = command.count > 2 && ["-lc", "-c"].contains(command[1]) ? command[2] : command.joined(separator: " ")
                let raw = String(decoding: (try? encoder.encode(["command": text])) ?? Data(), as: UTF8.self)
                entries.append(RemoteEntry(id: id, kind: .toolUse, text: String(raw.prefix(TranscriptTail.maxText)), toolID: callID, name: "Bash", command: String(text.prefix(TranscriptTail.maxText)), date: date))
                var result = RemoteEntry(id: callID.map { "\($0)-result" } ?? "\(record.timestamp)-1", kind: .toolResult, text: String((item.aggregatedOutput ?? "").prefix(textLimit)), toolID: callID, isError: item.exitCode.map { $0 != 0 } == true || item.status == "failed", date: date)
                result.markCut(full: item.aggregatedOutput ?? "", limit: textLimit)
                entries.append(result)
                continue
            }
            if record.type == "event_msg", type == "item_completed", item?.type == "McpToolCall" {
                let call = ((try? JSONSerialization.jsonObject(with: line)) as? [String: Any]).flatMap { ($0["payload"] as? [String: Any])?["item"] as? [String: Any] } ?? [:]
                let name = "mcp__\(call["server"] as? String ?? "")__\(call["tool"] as? String ?? "")"
                let arguments = call["arguments"] as? [String: Any] ?? [:]
                let raw = String(decoding: (try? JSONSerialization.data(withJSONObject: arguments, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data(), as: UTF8.self)
                entries.append(RemoteEntry(id: id, kind: .toolUse, text: String(raw.prefix(TranscriptTail.maxText)), toolID: callID, name: String(name.prefix(TranscriptTail.maxText)), date: date, detail: TranscriptTail.toolDetail(name: name, input: arguments).map { String($0.prefix(TranscriptTail.maxDetail)) }))
                let outcome = call["result"] as? [String: Any]
                let output = (outcome?["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
                var result = RemoteEntry(id: callID.map { "\($0)-result" } ?? "\(record.timestamp)-1", kind: .toolResult, text: String(output.prefix(textLimit)), toolID: callID, isError: outcome?["isError"] as? Bool == true || item?.status == "failed", date: date)
                result.markCut(full: output, limit: textLimit)
                entries.append(result)
                continue
            }
            if record.type == "event_msg", type == "item_completed", item?.type == "Extension", let item, item.kind == "web.search" || item.kind == "image_gen.generation" {
                if item.kind == "web.search" {
                    let raw = String(decoding: (try? encoder.encode(["query": item.query ?? ""])) ?? Data(), as: UTF8.self)
                    entries.append(RemoteEntry(id: id, kind: .toolUse, text: String(raw.prefix(TranscriptTail.maxText)), toolID: callID, name: "WebSearch", date: date, detail: item.query.map { String($0.prefix(TranscriptTail.maxDetail)) }))
                    let text = (item.results ?? []).prefix(8).map { "\($0.title ?? "") \($0.url ?? "")" }.joined(separator: "\n")
                    entries.append(RemoteEntry(id: callID.map { "\($0)-result" } ?? "\(record.timestamp)-1", kind: .toolResult, text: String(text.prefix(TranscriptTail.maxText)), toolID: callID, date: date))
                } else {
                    let failed = item.status == "failed"
                    entries.append(RemoteEntry(id: id, kind: .toolUse, text: "", toolID: callID, name: "ImageGen", date: date, detail: item.revisedPrompt.map { String($0.prefix(TranscriptTail.maxDetail)) }))
                    entries.append(RemoteEntry(id: callID.map { "\($0)-result" } ?? "\(record.timestamp)-1", kind: .toolResult, text: failed ? "Image generation failed" : "", toolID: callID, isError: failed, date: date))
                }
                continue
            }
            if record.type == "event_msg", type == "web_search_end" {
                let raw = String(decoding: (try? encoder.encode(["query": payload.query ?? ""])) ?? Data(), as: UTF8.self)
                entries.append(RemoteEntry(id: id, kind: .toolUse, text: String(raw.prefix(TranscriptTail.maxText)), toolID: callID, name: "WebSearch", date: date, detail: payload.query.map { String($0.prefix(TranscriptTail.maxDetail)) }))
                let text = (payload.results ?? []).prefix(8).map { "\($0.title ?? "") \($0.url ?? "")" }.joined(separator: "\n")
                entries.append(RemoteEntry(id: callID.map { "\($0)-result" } ?? "\(record.timestamp)-1", kind: .toolResult, text: String(text.prefix(TranscriptTail.maxText)), toolID: callID, date: date))
                continue
            }
            guard record.type == "response_item" else { continue }

            if type == "function_call" || type == "custom_tool_call" {
                let name = payload.name ?? ""
                if skippedNames.contains(name) || itemsEra && (execNames.contains(name) || type == "custom_tool_call" && name == "exec") {
                    skippedCall = callID
                    continue
                }
                if tools == .live, name == "apply_patch" || name == "exec" && payload.input?.contains("apply_patch") == true,
                   case let .permission("apply_patch", patch, _, _) = approval(for: payload, decoder: decoder) {
                    entries.append(RemoteEntry(id: id, kind: .toolUse, text: "", toolID: callID, name: "Edit", filePath: patchPath(in: patch)))
                    continue
                }
                let arguments = payload.arguments ?? ""
                let values = (try? decoder.decode(Arguments.self, from: Data(arguments.utf8)).strings) ?? [:]
                if execNames.contains(name) {
                    let text = values["cmd"] ?? values["command"] ?? ""
                    let raw = String(decoding: (try? encoder.encode(["command": text])) ?? Data(), as: UTF8.self)
                    entries.append(RemoteEntry(id: id, kind: .toolUse, text: String(raw.prefix(TranscriptTail.maxText)), toolID: callID, name: "Bash", command: String(text.prefix(TranscriptTail.maxText)), date: date))
                    continue
                }
                if type == "custom_tool_call", name == "exec" {
                    let input = payload.input ?? ""
                    let commands = scriptStrings(input, after: commandField, decoder: decoder)
                    let command = commands.isEmpty ? nil : commands.joined(separator: "\n")
                    if tools == .live, command == nil {
                        entries.append(RemoteEntry(id: id, kind: .toolUse, text: "", toolID: callID, name: "Script", detail: "Running script"))
                        continue
                    }
                    let detail = input.contains("apply_patch") ? "apply_patch" : String((input.split(separator: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "").prefix(120))
                    let raw = command.map { String(decoding: (try? encoder.encode(["command": $0])) ?? Data(), as: UTF8.self) } ?? input
                    entries.append(RemoteEntry(id: id, kind: .toolUse, text: String(raw.prefix(TranscriptTail.maxText)), toolID: callID, name: command == nil ? "Script" : "Bash", command: command.map { String($0.prefix(TranscriptTail.maxText)) }, date: date, detail: command == nil ? detail : nil))
                    continue
                }
                if name == "spawn_agent" {
                    let title = CodexSubagents.spawnMessage(values) ?? values["task_name"]
                    let raw = String(decoding: (try? encoder.encode(["subagent_type": values["agent_type"] ?? "Agent"])) ?? Data(), as: UTF8.self)
                    entries.append(RemoteEntry(id: id, kind: .toolUse, text: raw, toolID: callID, name: "Agent", date: date, detail: title.map { String($0.prefix(TranscriptTail.maxDetail)) }))
                    continue
                }
                let detail = ["message", "prompt", "task", "query", "url", "path", "cmd"].compactMap { values[$0] }.first
                entries.append(RemoteEntry(id: id, kind: .toolUse, text: String(arguments.prefix(TranscriptTail.maxText)), toolID: callID, name: name == "update_plan" ? "TodoWrite" : name, date: date, detail: name == "update_plan" ? nil : detail.map { String($0.prefix(TranscriptTail.maxDetail)) }))
                continue
            }
            guard type == "function_call_output" || type == "custom_tool_call_output", previousSkippedCall == nil || previousSkippedCall != callID else { continue }

            if tools == .live {
                entries.append(RemoteEntry(id: id, kind: .toolResult, text: "", toolID: callID))
                continue
            }
            if case .unrecognized? = payload.output { continue }

            var output = payload.output?.text ?? ""
            let isError = output.range(of: #"Process exited with code (?!0\b)-?\d+"#, options: .regularExpression) != nil
            if type == "custom_tool_call_output", case let .blocks(blocks)? = payload.output {
                let texts = blocks.filter { $0.type == "input_text" }.compactMap(\.text)
                output = texts.dropFirst(texts.first.map { $0.hasPrefix("Script completed") || $0.hasPrefix("Script running") } == true ? 1 : 0).joined(separator: "\n")
            } else if output.hasPrefix("Chunk ID:") || output.hasPrefix("Wall time:") || output.hasPrefix("Process exited with code "), let range = output.range(of: "Output:\n") {
                output = String(output[range.upperBound...])
            }
            var refs: [RemoteImageRef] = []
            if case let .blocks(blocks)? = payload.output {
                refs = blocks.filter { $0.type == "input_image" }.enumerated().compactMap { index, block in block.imageURL.map { RemoteImageRef(id: "\(id)#\(index)", bytes: $0.utf8.count * 3 / 4) } }
            }
            var result = RemoteEntry(id: id, kind: .toolResult, text: String(output.prefix(textLimit)), toolID: callID, isError: isError, date: date, imageRefs: refs.isEmpty ? nil : refs)
            result.markCut(full: output, limit: textLimit)
            entries.append(result)
        }
        return (entries, isTurnOpen)
    }
}
