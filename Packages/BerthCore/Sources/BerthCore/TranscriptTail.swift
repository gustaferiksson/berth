import Foundation

public enum TranscriptTail {
    public struct Chunk: Codable, Sendable {
        public var entries: [RemoteEntry]
        public let end: Int
        public let isContinuation: Bool
        public let queue: [String]
        public let imageLines: [String: Range<Int>]
        public var isTurnOpen: Bool?
        public var start = 0
        public var dequeued: [String] = []

        public var queuedPrompts: [String] {
            queue.filter { !$0.isEmpty && !$0.hasPrefix("<") }
        }

        public var dequeuedPrompts: [String] {
            dequeued.filter { !$0.isEmpty && !$0.hasPrefix("<") }
        }
    }

    public static let earlierBytes = 8 * 1024 * 1024
    static let tailBytes = 256 * 1024
    static let longTailBytes = 4 * 1024 * 1024
    static let maxTailBytes = 32 * 1024 * 1024
    static let maxText = 4000
    static let maxApprovalInputBytes = 64 * 1024
    static let maxProse = 100_000
    static let minEntries = 50
    static let minPrompts = 5
    static let maxDetail = 300
    static let maxImages = 4
    static let thumbnailPixels = 1000
    static let maxThumbnailBytes = 300 * 1024

    static func cappedProse(_ text: String) -> String {
        let count = text.count
        guard count > maxProse else { return text }

        return text.prefix(maxProse) + "\n\n[Message truncated, \(count - maxProse) more characters not shown]"
    }

    public static func read(_ url: URL, after offset: Int?, queue: [String] = [], includeSidechain: Bool = false, includesCompaction: Bool = false) -> Chunk? {
        readWindow(url, after: offset) { data, dropFirst, start, continuation in
            let parsed = entries(in: data, dropFirst: dropFirst, queue: continuation ? queue : [], baseOffset: start, includeSidechain: includeSidechain, includesCompaction: includesCompaction)
            return Chunk(entries: parsed.entries, end: start + parsed.consumed, isContinuation: continuation, queue: parsed.queue, imageLines: parsed.imageLines, start: parsed.start, dequeued: parsed.dequeued)
        }
    }

    public static func readEarlier(_ url: URL, before: Int, maxBytes: Int = earlierBytes) -> Chunk? {
        readEarlier(url, before: before, maxBytes: maxBytes, boundary: TranscriptActivity.compactionMarker) { lines, start in
            let parsed = entries(in: lines, dropFirst: false, queue: [], baseOffset: start, includesCompaction: true, maxLineBytes: TranscriptActivity.maxLineBytes)
            return Chunk(entries: parsed.entries, end: before, isContinuation: false, queue: [], imageLines: parsed.imageLines, start: start)
        }
    }

    // Reads the lines before `before` back to the previous `boundary` record (which opens the chunk), or at most `maxBytes`, without touching the rest of the file
    static func readEarlier(_ url: URL, before: Int, maxBytes: Int, boundary: Data?, parse: (_ lines: Data, _ start: Int) -> Chunk) -> Chunk? {
        guard before > 0, let handle = try? FileHandle(forReadingFrom: url) else { return nil }

        defer { try? handle.close() }
        let windowStart = max(0, before - maxBytes)
        guard (try? handle.seek(toOffset: UInt64(windowStart))) != nil, let window = try? handle.read(upToCount: before - windowStart), window.count == before - windowStart else { return nil }

        let lower = earlierLowerBound(in: window, windowStart: windowStart, boundary: boundary)
        let start = lower == window.endIndex ? windowStart : windowStart + lower
        return parse(window[lower...], start)
    }

    // Where a chunk's first complete line starts: a window that begins mid-file drops its partial first line
    static func loadedStart(of data: Data, dropFirst: Bool, windowStart: Int) -> Int {
        guard dropFirst else { return windowStart }

        return windowStart + (data.firstIndex(of: UInt8(ascii: "\n")).map { data.distance(from: data.startIndex, to: $0) + 1 } ?? data.count)
    }

    private static func earlierLowerBound(in window: Data, windowStart: Int, boundary: Data?) -> Int {
        if let boundary, let hit = window.range(of: boundary, options: .backwards), let newline = window[..<hit.lowerBound].lastIndex(of: UInt8(ascii: "\n")) { return newline + 1 }

        guard windowStart > 0 else { return 0 }

        return window.firstIndex(of: UInt8(ascii: "\n")).map { $0 + 1 } ?? window.endIndex
    }

    static func readWindow(_ url: URL, after offset: Int?, parse: (Data, Bool, Int, Bool) -> Chunk) -> Chunk? {
        guard let handle = try? FileHandle(forReadingFrom: url), let size = (try? handle.seekToEnd()).map(Int.init) else { return nil }

        defer { try? handle.close() }
        if let offset, offset >= 0, offset <= size, size - offset <= maxTailBytes {
            guard (try? handle.seek(toOffset: UInt64(offset))) != nil else { return nil }

            return parse((try? handle.readToEnd()) ?? Data(), false, offset, true)
        }
        var window = tailBytes
        while true {
            let start = max(0, size - window)
            guard (try? handle.seek(toOffset: UInt64(start))) != nil else { return nil }

            let chunk = parse((try? handle.readToEnd()) ?? Data(), start > 0, start, false)
            let wantedPrompts = window < longTailBytes ? minPrompts : 1
            if start == 0 || window >= maxTailBytes || chunk.entries.count >= minEntries && chunk.entries.count(where: { $0.kind == .prompt }) >= wantedPrompts { return chunk }

            window *= 2
        }
    }

    // Claude Code saves mid-turn updates as thinking blocks whose signature decodes to bytes containing "narration" (real thinking says "thinking")
    static func isNarration(signature: String?) -> Bool {
        guard let signature else { return false }

        let prefix = signature.prefix(256)
        let padded = prefix + String(repeating: "=", count: (4 - prefix.count % 4) % 4)

        return Data(base64Encoded: String(padded)).map { $0.range(of: Data("narration".utf8)) != nil } ?? false
    }

    static func entries(in data: Data, dropFirst: Bool, queue: [String], baseOffset: Int = 0, includeSidechain: Bool = false, includesCompaction: Bool = false, maxLineBytes: Int = .max, textLimit: Int = maxText) -> (entries: [RemoteEntry], consumed: Int, queue: [String], imageLines: [String: Range<Int>], start: Int, dequeued: [String]) {
        let consumed = data.lastIndex(of: UInt8(ascii: "\n")).map { data.distance(from: data.startIndex, to: $0) + 1 } ?? 0
        let allLines = data.prefix(consumed).split(separator: UInt8(ascii: "\n"))
        let lines = allLines.dropFirst(dropFirst ? 1 : 0)
        let loadedStart = baseOffset + (dropFirst ? allLines.first.map { $0.endIndex + 1 - data.startIndex } ?? consumed : 0)
        let decoder = JSONDecoder()
        let entriesOf = { (rawLine: Data) -> [RemoteEntry] in
            let line = TranscriptImages.redactingImageData(rawLine)
            guard !line.starts(with: Data(#"{"type":"api-request"#.utf8)),
                  line.range(of: Data(#""type":"user""#.utf8)) != nil || line.range(of: Data(#""type":"assistant""#.utf8)) != nil || line.range(of: Data(#""type":"queued_command""#.utf8)) != nil
                  || line.range(of: Data("<local-command-stdout>".utf8)) != nil || line.range(of: Data("<command-name>".utf8)) != nil || line.range(of: diagnosticsMarker) != nil || noticeMarkers.contains(where: { line.range(of: $0) != nil }) || includesCompaction && line.range(of: TranscriptActivity.compactionMarker) != nil,
                  let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let type = object["type"] as? String,
                  includeSidechain || object["isSidechain"] as? Bool != true, object["isMeta"] as? Bool != true || ["peer", "channel"].contains((object["origin"] as? [String: Any])?["kind"] as? String),
                  let uuid = (object["uuid"] as? String).map({ String($0.prefix(maxText)) })
            else { return [] }

            let date = (object["timestamp"] as? String).flatMap { try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse($0) }

            if includesCompaction, type == "system", object["subtype"] as? String == "compact_boundary" {
                return [RemoteEntry(id: uuid, kind: .toolResult, text: "", name: "compaction", date: date)]
            }

            if let notice = notice(in: object, type: type, id: uuid, date: date) { return [notice] }

            if type == "system", object["subtype"] as? String == "local_command", let content = object["content"] as? String,
               let slash = slashPrompt(text: content, id: uuid, date: date) {
                return [slash]
            }

            if type == "system", object["subtype"] as? String == "local_command", let content = object["content"] as? String,
               let stdout = content.wholeMatch(of: /(?s)\s*<local-command-stdout>(.*)<\/local-command-stdout>\s*/) {
                let run = object["commandRun"] as? [String: Any]
                let invocation = (run?["command"] as? String).map { slashInvocation($0.hasPrefix("/") ? $0 : "/" + $0, args: run?["args"] as? String) }
                let text = stdout.1.trimmingCharacters(in: .whitespacesAndNewlines)
                return [RemoteEntry(id: uuid, kind: .toolResult, text: String(text.prefix(maxText)), name: "slash-output", command: invocation, date: date)]
            }

            if type == "attachment" {
                if let attachment = object["attachment"] as? [String: Any], attachment["type"] as? String == "diagnostics" { return diagnostics(in: attachment, id: uuid, date: date) }
                if let attachment = object["attachment"] as? [String: Any], let event = channelEvent(attachment["prompt"] as? String, origin: attachment["origin"], id: uuid, date: date) { return [event] }

                guard (try? decoder.decode(Record.self, from: Data(line)))?.isQueuedPrompt == true, let attachment = object["attachment"] as? [String: Any] else { return [] }

                let blocks = attachment["prompt"] as? [[String: Any]] ?? [["type": "text", "text": attachment["prompt"] as? String ?? ""]]
                let text = PromptTextPart.join(blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil })
                return [prompt(id: uuid, text: text, date: date, blocks: blocks)]
            }

            guard type == "user" || type == "assistant", let message = object["message"] as? [String: Any] else { return [] }

            let blocks = message["content"] as? [[String: Any]] ?? []
            if type == "user", let event = channelEvent(message["content"] as? String, origin: object["origin"], id: uuid, date: date) { return [event] }

            if type == "user", let record = try? decoder.decode(Record.self, from: Data(line)), let typed = record.message?.content.first(where: { $0.type == "text" }) {
                let raw = typed.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if let input = raw.wholeMatch(of: /(?s)<bash-input>(.*)<\/bash-input>/) {
                    let command = String(input.1.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxText))
                    return [RemoteEntry(id: uuid, kind: .prompt, text: command, name: "bash", command: command, date: date)]
                }
                if let output = raw.wholeMatch(of: /(?s)(?:<bash-stdout>(?<stdout>.*?)<\/bash-stdout>\s*)?(?:<bash-stderr>(?<stderr>.*)<\/bash-stderr>)?/),
                   output.stdout != nil || output.stderr != nil {
                    let stdout = output.stdout?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let stderr = output.stderr?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    var entry = RemoteEntry(id: uuid, kind: .toolResult, text: String(stdout.prefix(maxText)), name: "bash-output", date: date, detail: stderr.isEmpty ? nil : String(stderr.prefix(maxDetail)))
                    entry.parentID = object["parentUuid"] as? String
                    return [entry]
                }
                if line.range(of: Data("<command-name>".utf8)) != nil, let slash = slashPrompt(record, id: uuid, date: date) { return [slash] }

                if raw.hasPrefix(DelegatePolicy.resultOpenTag) { return [prompt(id: uuid, text: raw, date: date, blocks: blocks)] }

                if let text = record.typedPrompt(includingSidechain: includeSidechain) {
                    return [prompt(id: uuid, text: text, date: date, blocks: blocks)]
                }
            }

            return blocks.enumerated().compactMap { index, block in
                let id = "\(uuid)-\(index)"
                if type == "assistant", let blockType = block["type"] as? String, blockType == "text" || blockType == "thinking",
                   blockType == "text" || isNarration(signature: block["signature"] as? String),
                   let text = block[blockType] as? String, !text.isEmpty {
                    return RemoteEntry(id: id, kind: .reply, text: cappedProse(text), isError: object["isApiErrorMessage"] as? Bool == true, date: date)
                }
                if type == "assistant", block["type"] as? String == "server_tool_use", block["name"] as? String == "advisor" {
                    return RemoteEntry(id: id, kind: .toolUse, text: "{}", toolID: (block["id"] as? String).map { String($0.prefix(maxText)) }, name: "advisor", date: date)
                }
                if type == "assistant", block["type"] as? String == "advisor_tool_result" {
                    return RemoteEntry(id: id, kind: .toolResult, text: "", toolID: (block["tool_use_id"] as? String).map { String($0.prefix(maxText)) }, date: date)
                }
                if type == "assistant", block["type"] as? String == "tool_use", let name = block["name"] as? String {
                    let input = block["input"] as? [String: Any] ?? [:]
                    let raw = (try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
                    let keepsWhole = (name == "ExitPlanMode" || name == "AskUserQuestion") && raw.count <= maxApprovalInputBytes
                    let text = keepsWhole ? String(decoding: raw, as: UTF8.self) : String(String(decoding: raw, as: UTF8.self).prefix(maxText))
                    let question = ((input["questions"] as? [[String: Any]])?.first)?["question"] as? String

                    let oldFull = input["old_string"] as? String
                    let newFull = input["new_string"] as? String ?? input["content"] as? String
                    var entry = RemoteEntry(
                        id: id,
                        kind: .toolUse,
                        text: text,
                        toolID: (block["id"] as? String).map { String($0.prefix(maxText)) },
                        name: String(name.prefix(maxText)),
                        command: (input["command"] as? String).map { String($0.prefix(maxText)) },
                        filePath: (input["file_path"] as? String ?? input["notebook_path"] as? String).map { String($0.prefix(maxText)) },
                        oldText: oldFull.map { String($0.prefix(textLimit)) },
                        newText: newFull.map { String($0.prefix(textLimit)) },
                        date: date,
                        detail: (question ?? toolDetail(name: name, input: input)).map { String($0.prefix(maxDetail)) }
                    )
                    if let longest = [newFull, oldFull].compactMap(\.self).max(by: { $0.count < $1.count }) { entry.markCut(full: longest, limit: textLimit) }
                    return entry
                }
                guard type == "user", block["type"] as? String == "tool_result" else { return nil }

                let blockContent = block["content"] as? String ?? (block["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
                let isVirtualResult = (block["tool_use_id"] as? String)?.hasPrefix("repl_") == true
                let content = blockContent.isEmpty && isVirtualResult ? virtualResultText(object["toolUseResult"] as? [String: Any] ?? [:]) : blockContent
                let refs = TranscriptImages.refs(in: block, entryID: id)
                var result = RemoteEntry(id: id, kind: .toolResult, text: String(content.prefix(textLimit)), toolID: (block["tool_use_id"] as? String).map { String($0.prefix(maxText)) }, isError: block["is_error"] as? Bool ?? false, date: date, imageRefs: refs.isEmpty ? nil : refs)
                result.markCut(full: content, limit: textLimit)
                if blocks.count == 1, !result.isError { result.hunks = hunks(in: object["toolUseResult"]) }
                return result
            }
        }
        let scanned = lines.map { line in
            let start = baseOffset + line.startIndex - data.startIndex
            return (entries: line.count > maxLineBytes ? [] : entriesOf(line), range: start..<start + line.count, link: TranscriptLinks.link(of: line))
        }
        let links = Dictionary(scanned.compactMap(\.link).map { ($0.uuid, $0.parent) }) { $1 }
        let entryRecords = Set(scanned.lazy.filter { !$0.entries.isEmpty }.compactMap { $0.link?.uuid })
        let parsed = scanned.map { line in
            guard let link = line.link else { return (entries: line.entries, range: line.range) }

            let parentID = TranscriptLinks.nearestEntryAncestor(of: link.parent, links: links, entryRecords: entryRecords)
            return (entries: line.entries.map { entry in
                var entry = entry
                entry.recordID = link.uuid
                entry.parentID = parentID
                return entry
            }, range: line.range)
        }
        let entries = parsed.flatMap(\.entries)
        let readImages = Set(entries.lazy.filter { $0.kind == .toolUse && $0.name == "Read" && TranscriptImages.isImagePath($0.filePath) }.compactMap(\.toolID))
        let resolved = entries.map { entry in
            guard entry.kind == .toolResult, !entry.isError, entry.imageRefs == nil, let toolID = entry.toolID, readImages.contains(toolID) else { return entry }

            var entry = entry
            entry.imageRefs = [RemoteImageRef(id: "\(entry.id)-file", bytes: 0)]
            return entry
        }
        var queue = queue
        var dequeued: [String] = []
        for (line, parsedLine) in zip(lines, parsed) {
            if line.range(of: Data(#""type":"queue-operation""#.utf8)) != nil, let record = try? decoder.decode(Record.self, from: Data(line)) {
                if record.operation == "enqueue" {
                    queue.append(record.content ?? "")
                } else if record.operation == "dequeue", !queue.isEmpty {
                    dequeued.append(queue.removeFirst())
                } else if record.operation == "remove", let index = queue.firstIndex(of: record.content ?? "") {
                    queue.remove(at: index)
                } else if record.operation == "popAll" {
                    queue.removeAll()
                }
            }
            for entry in parsedLine.entries where entry.kind == .prompt && entry.name != "bash" {
                let text = PendingPrompts.normalised(entry.text)
                if !text.isEmpty, let index = queue.firstIndex(where: { PendingPrompts.normalised($0) == text }) { queue.remove(at: index) }
            }
        }
        let rangeByEntry = Dictionary(parsed.flatMap { line in line.entries.map { ($0.id, line.range) } }) { $1 }
        let resultLines = resolved.flatMap { entry in (entry.imageRefs ?? []).compactMap { ref in rangeByEntry[entry.id].map { (ref.id, $0) } } }
        let promptLines = resolved.flatMap { entry in (entry.images ?? []).indices.compactMap { index in rangeByEntry[entry.id].map { (TranscriptImages.promptImageID(entryID: entry.id, index: index), $0) } } }
        let imageLines = Dictionary(resultLines + promptLines) { $1 }
        return (resolved, consumed, queue, imageLines, loadedStart, dequeued)
    }

    // The newest tool_use and tool_result records for an id, read whole instead of cut to the inline cap
    public static func toolOutput(of toolID: String, in transcript: URL) -> RemoteToolOutput? {
        guard !toolID.isEmpty, !toolID.contains(where: { $0 == "\"" || $0 == "\\" }), let data = try? Data(contentsOf: transcript, options: .alwaysMapped) else { return nil }

        let lines = [[#""id":"\#(toolID)""#, #""type":"tool_use""#], [#""tool_use_id":"\#(toolID)""#]].compactMap { TranscriptImages.lineData(containing: $0, in: data) }
        let entries = lines.flatMap { Self.entries(in: $0 + Data("\n".utf8), dropFirst: false, queue: [], includeSidechain: true, textLimit: .max).entries }
        let use = entries.last { $0.kind == .toolUse && $0.toolID == toolID }
        let result = entries.last { $0.kind == .toolResult && $0.toolID == toolID }
        guard use != nil || result != nil else { return nil }

        return RemoteToolOutput(text: result?.text, oldText: use?.oldText, newText: use?.newText)
    }

    static let diagnosticsMarker = Data(#""type":"diagnostics""#.utf8)
    static let maxHunkLines = 2000

    static func toolDetail(name: String, input: [String: Any]) -> String? {
        let text = { (key: String) in input[key] as? String }
        let number = { (key: String) in (input[key] as? Int).map(String.init) }
        return switch name {
        case "EnterWorktree": text("name") ?? text("path")
        case "ExitWorktree": text("action")
        case "CronCreate": [text("cron"), text("prompt")].compactMap(\.self).joined(separator: " ")
        case "CronDelete": text("id")
        case "ScheduleWakeup": [number("delaySeconds").map { "in \($0)s" }, text("reason")].compactMap(\.self).joined(separator: " ")
        case "SendUserFile": text("caption") ?? (input["files"] as? [String])?.map { URL(filePath: $0).lastPathComponent }.joined(separator: ", ")
        case "Artifact": text("title") ?? text("description")
        case "mcp__berth__delegate_task": DelegatePolicy.childTitle(title: text("title"), prompt: text("prompt") ?? "")
        case "Workflow": text("scriptPath").map { URL(filePath: $0).lastPathComponent } ?? text("script").flatMap { $0.split(separator: "\n").first.map(String.init) }
        default: ["description", "pattern", "query", "url", "skill", "message"].lazy.compactMap { input[$0] as? String }.first
        }
    }

    static func hunks(in toolUseResult: Any?) -> [RemoteHunk]? {
        guard let patch = (toolUseResult as? [String: Any])?["structuredPatch"] as? [[String: Any]], !patch.isEmpty else { return nil }

        var remaining = maxHunkLines
        let hunks = patch.compactMap { hunk -> RemoteHunk? in
            guard remaining > 0, let oldStart = hunk["oldStart"] as? Int, let newStart = hunk["newStart"] as? Int, let lines = hunk["lines"] as? [String] else { return nil }

            let kept = lines.prefix(remaining).map { String($0.prefix(maxText)) }
            remaining -= kept.count
            return RemoteHunk(oldStart: oldStart, newStart: newStart, lines: kept)
        }
        return hunks.isEmpty ? nil : hunks
    }

    static func diagnostics(in attachment: [String: Any], id: String, date: Date?) -> [RemoteEntry] {
        guard attachment["isNew"] as? Bool != false else { return [] }

        return (attachment["files"] as? [[String: Any]] ?? []).enumerated().compactMap { index, file in
            guard let uri = file["uri"] as? String, let path = URL(string: uri)?.path, !path.isEmpty, let count = (file["diagnostics"] as? [Any])?.count, count > 0 else { return nil }

            var entry = RemoteEntry(id: "\(id)-diagnostics-\(index)", kind: .toolResult, text: "", name: "diagnostics", filePath: String(path.prefix(maxText)), date: date)
            entry.issueCount = count
            return entry
        }
    }

    static let noticeMarkers = ["task-notification", "\"kind\":\"peer\"", "\"subtype\":\"away_summary\"", "\"subtype\":\"informational\"", "\"subtype\":\"scheduled_task_fire\"", "\"subtype\":\"agents_killed\""].map { Data($0.utf8) }

    // One-line rows for records Claude Code writes that are not typed prompts: command is the notice kind, detail the status or sender
    static func notice(in object: [String: Any], type: String, id: String, date: Date?) -> RemoteEntry? {
        func entry(_ kind: String, _ text: String, _ detail: String? = nil) -> RemoteEntry? {
            let oneLine = { (text: String, limit: Int) in String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit)) }
            guard !oneLine(text, maxText).isEmpty else { return nil }

            return RemoteEntry(id: id, kind: .toolResult, text: oneLine(text, maxText), name: "notice", command: kind, date: date, detail: detail.map { oneLine($0, maxDetail) }.flatMap { $0.isEmpty ? nil : $0 })
        }

        if type == "system" {
            let content = object["content"] as? String ?? ""
            return switch object["subtype"] as? String {
            case "away_summary": entry("recap", content.replacing(SessionRecap.recapSuffix, with: ""))
            case "informational": entry(object["level"] as? String == "warning" ? "warning" : "info", content)
            case "scheduled_task_fire": entry("scheduled", object["prompt"] as? String ?? "Scheduled task", object["cron"] as? String)
            case "agents_killed": entry("killed", "Background agents stopped")
            default: nil
            }
        }

        guard type == "user", let origin = object["origin"] as? [String: Any], let kind = origin["kind"] as? String else { return nil }

        if kind == "peer" {
            return entry("peer", origin["body"] as? String ?? "Message from another session", origin["name"] as? String)
        }

        guard kind == "task-notification" else { return nil }

        let message = object["message"] as? [String: Any]
        let content = message?["content"] as? String ?? (message?["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""
        let summary = content.firstMatch(of: /(?s)<summary>(.*?)<\/summary>/).map { String($0.1) }
        let status = content.firstMatch(of: /(?s)<status>(.*?)<\/status>/).map { String($0.1) }
        return entry("task", summary ?? "Background task update", status)
    }

    private static func slashPrompt(_ record: Record, id: String, date: Date?) -> RemoteEntry? {
        guard record.isCompactSummary != true, record.origin == nil || record.origin?.kind == "human" else { return nil }

        return slashPrompt(text: record.message?.content.filter { $0.type == "text" }.compactMap(\.text).joined(separator: "\n") ?? "", id: id, date: date)
    }

    private static func slashPrompt(text: String, id: String, date: Date?) -> RemoteEntry? {
        guard let match = text.wholeMatch(of: /(?s)\s*(?:<command-message>[^<]*<\/command-message>\s*)?<command-name>\s*(\/[^\s<>]+)\s*<\/command-name>\s*(?:<command-message>[^<]*<\/command-message>\s*)?(?:<command-args>(.*)<\/command-args>\s*)?/) else { return nil }

        let name = String(match.1.prefix(maxText))
        return RemoteEntry(id: id, kind: .prompt, text: slashInvocation(name, args: match.2.map(String.init)), name: "slash", command: name, date: date)
    }

    private static func slashInvocation(_ name: String, args: String?) -> String {
        let args = args?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return String((args.isEmpty ? name : name + " " + args).prefix(maxText))
    }

    // Code Mode's virtual tool_result records carry an empty content; the inner tool's output is in toolUseResult
    static func virtualResultText(_ result: [String: Any]) -> String {
        if result["delegateId"] is String, let json = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys, .withoutEscapingSlashes]) { return String(decoding: json, as: UTF8.self) }

        if let task = result["backgroundTaskId"] as? String { return "Command running in background with ID: \(task)" }

        if result["isAsync"] as? Bool == true, let agent = result["agentId"] as? String { return "Async agent launched successfully.\nagentId: \(agent)" }

        let output = [result["stdout"] as? String, result["stderr"] as? String].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: "\n")
        if !output.isEmpty { return output }

        if let content = (result["file"] as? [String: Any])?["content"] as? String { return content }

        let blocks = (result["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
        return blocks.isEmpty ? result["message"] as? String ?? "" : blocks
    }

    static func thumbnail(of data: Data) -> Data? {
        [(thumbnailPixels, 0.85), (thumbnailPixels, 0.6), (640, 0.5)].lazy.compactMap { TranscriptImages.jpeg(data, maxPixel: $0.0, quality: $0.1) }.first { $0.count <= maxThumbnailBytes }
    }

    private static func channelEvent(_ content: String?, origin: Any?, id: String, date: Date?) -> RemoteEntry? {
        guard (origin as? [String: Any])?["kind"] as? String == "channel",
              let inner = content?.firstMatch(of: /(?s)^\s*<channel source="[^"]*"[^>]*>\s*(.*?)\s*<\/channel>\s*$/).map({ String($0.1) }) else { return nil }

        if let news = PullRequestNews.caption(of: inner) { return RemoteEntry(id: id, kind: .toolResult, text: news, name: "notice", command: PullRequestNews.noticeCommand, date: date) }

        return inner.hasPrefix(DelegatePolicy.resultOpenTag) ? prompt(id: id, text: inner, date: date, blocks: []) : nil
    }

    static func prompt(id: String, text: String, date: Date?, blocks: [[String: Any]]) -> RemoteEntry {
        let imageBlocks = blocks.filter { $0["type"] as? String == "image" }
        let placeholders = text.matches(of: PromptTextPart.imageToken).compactMap { Int($0.output.1) }
        let numbered = imageBlocks.enumerated().lazy.compactMap { index, block -> (number: Int, data: Data)? in
            guard let base64 = (block["source"] as? [String: Any])?["data"] as? String,
                  let data = Data(base64Encoded: base64),
                  let thumbnail = thumbnail(of: data)
            else { return nil }

            return (placeholders.count == imageBlocks.count ? placeholders[index] : index + 1, thumbnail)
        }.prefix(maxImages)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = trimmed.wholeMatch(of: PromptTextPart.pastedBlock).map { $0.output.1.trimmingCharacters(in: .whitespacesAndNewlines) } ?? trimmed
        return RemoteEntry(id: id, kind: .prompt, text: cappedProse(shown), date: date, images: numbered.isEmpty ? nil : numbered.map(\.data), imageNumbers: numbered.isEmpty ? nil : numbered.map(\.number))
    }
}
