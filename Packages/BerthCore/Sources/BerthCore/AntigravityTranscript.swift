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
        let cacheReadTokens: Int?

        enum CodingKeys: String, CodingKey {
            case type, content, status, error, thinking, model
            case index = "step_index"
            case inputTokens = "input_tokens"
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

    static func read(_ url: URL, after offset: Int?, queue: [String]) -> TranscriptTail.Chunk? {
        TranscriptTail.readWindow(url, after: offset) { data, dropFirst, start, continuation in
            let newline = UInt8(ascii: "\n")
            let consumed = data.lastIndex(of: newline).map { data.distance(from: data.startIndex, to: $0) + 1 } ?? 0
            let lines = data.prefix(consumed).split(separator: newline, omittingEmptySubsequences: false).dropFirst(dropFirst ? 1 : 0)
            let entries = Self.entries(in: lines)
            return TranscriptTail.Chunk(entries: entries, end: start + consumed, isContinuation: continuation, queue: queue, imageLines: [:], isTurnOpen: nil)
        }
    }

    private static func entries(in lines: ArraySlice<Data>) -> [RemoteEntry] {
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let dateFormat = Date.ISO8601FormatStyle()
        var entries: [RemoteEntry] = []
        for line in lines where !line.isEmpty {
            guard let step = try? decoder.decode(Step.self, from: line), let index = step.index, index >= 0 else { continue }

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
                    entries.append(toolUse(call, toolID: toolID, date: date, encoder: encoder))
                }

            case "GENERIC":
                let result = step.result
                entries.append(RemoteEntry(id: id, kind: .toolResult, text: String(result.text.prefix(TranscriptTail.maxText)), toolID: id, isError: result.isError, date: date))

            default:
                continue
            }
        }
        return entries
    }

    private static func toolUse(_ call: Step.ToolCall, toolID: String, date: Date?, encoder: JSONEncoder) -> RemoteEntry {
        let id = "\(toolID)-use"
        let values = call.args?.strings ?? [:]
        let edits = call.args?.edits ?? []
        let name = String(call.displayName.prefix(TranscriptTail.maxText))
        switch call.name {
        case "run_command":
            let command = values["CommandLine"] ?? ""
            let raw = String(decoding: (try? encoder.encode(["command": command])) ?? Data(), as: UTF8.self)
            let detail = values["toolSummary"].map { String($0.prefix(TranscriptTail.maxDetail)) }
            return RemoteEntry(id: id, kind: .toolUse, text: String(raw.prefix(TranscriptTail.maxText)), toolID: toolID, name: name, command: String(command.prefix(TranscriptTail.maxText)), date: date, detail: detail)

        case "read_file", "edit_file", "write_file":
            let path = values["Path"].map { String($0.prefix(TranscriptTail.maxText)) }
            let targets = values["Target"].map { [$0] } ?? edits.compactMap(\.target)
            let replacements = values["Replacement"].map { [$0] } ?? edits.compactMap(\.replacement)
            let old = call.name == "edit_file" && !targets.isEmpty ? targets.joined(separator: "\n") : nil
            let new = call.name == "edit_file" ? (replacements.isEmpty ? nil : replacements.joined(separator: "\n")) : call.name == "write_file" ? values["Content"] : nil
            return RemoteEntry(id: id, kind: .toolUse, text: "", toolID: toolID, name: name, filePath: path, oldText: old.map { String($0.prefix(TranscriptTail.maxText)) }, newText: new.map { String($0.prefix(TranscriptTail.maxText)) }, date: date)

        case "update_steps":
            let raw = String(decoding: (try? encoder.encode(["steps": call.args?.steps ?? []])) ?? Data(), as: UTF8.self)
            return RemoteEntry(id: id, kind: .toolUse, text: String(raw.prefix(TranscriptTail.maxText)), toolID: toolID, name: name, date: date)

        default:
            let detail = call.name == "search_web" ? values["query"] : values.sorted { $0.key < $1.key }.first { !$0.value.allSatisfy(\.isWhitespace) }?.value
            return RemoteEntry(id: id, kind: .toolUse, text: "", toolID: toolID, name: name, date: date, detail: detail.map { String($0.prefix(TranscriptTail.maxDetail)) })
        }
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
        case edits = "Edits", steps
    }

    let strings: [String: String]
    let edits: [Edit]
    let steps: [PlanStep]

    init(from decoder: any Decoder) throws {
        strings = try CodexTranscript.Arguments(from: decoder).strings
        let container = try decoder.container(keyedBy: CodingKeys.self)
        edits = (try? container.decode([Edit].self, forKey: .edits)) ?? []
        steps = (try? container.decode([PlanStep].self, forKey: .steps)) ?? []
    }
}
