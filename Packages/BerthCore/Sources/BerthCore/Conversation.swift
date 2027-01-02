import Foundation

public enum PromptTextPart: Sendable {
    case text(Substring)
    case image(token: Substring, number: Int)
    case pasted(Substring)

    public static var imageToken: Regex<(Substring, Substring)> { /\[Image #(\d+)\]/ }
    public static var pastedBlock: Regex<(Substring, Substring)> { /<pasted_content(?: id="[^"]*")?>(?s:(.*?))<\/pasted_content(?: id="[^"]*")?>/ }
    public static var fence: Regex<(Substring, ticks: Substring, language: Substring, body: Substring, close: Substring?)> {
        /(?m)^[\t ]*(?<ticks>`{3,})(?<language>[^`\r\n]*)(?:\R|\z)(?<body>(?s:.*?))(?:(?<close>^[\t ]*\k<ticks>`*[\t ]*(?:\R|\z))|\z)/
    }

    public static func prose(in text: String) -> [Substring] {
        text.split(separator: fence).flatMap { prose in
            split(prose).compactMap { part in
                guard case let .text(value) = part else { return nil }

                return value
            }
        }
    }

    public static func join(_ blocks: [String]) -> String {
        let isTag = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines).wholeMatch(of: imageToken) != nil }
        return blocks.enumerated().reduce(into: "") { result, entry in
            let breaksLine = result.hasSuffix("\n") || entry.element.hasPrefix("\n")
            if entry.offset > 0, !breaksLine, !isTag(entry.element), !isTag(blocks[entry.offset - 1]) { result += "\n" }
            result += entry.element
        }
    }

    public static func tidied(_ text: String) -> String {
        text
            .replacing(pastedBlock) { $0.output.1.trimmingCharacters(in: .whitespacesAndNewlines) }
            .replacing(/(?m)^((?:[ \t]*\[Image #\d+\])+)[ \t]*\n\s*(?=\S)/) { "\($0.output.1) " }
            .replacing(/\n[ \t]*(?:\n[ \t]*){2,}/, with: "\n\n")
    }

    public static func removingImageTags(_ numbers: [Int], from text: String) -> String {
        let stripped = text.replacing(imageToken) { numbers.contains(Int($0.output.1) ?? -1) ? "" : String($0.output.0) }
        let collapsed = stripped == text ? text : stripped.replacing(/\n[ \t]*(\n[ \t]*)+/, with: "\n\n")
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func plain(_ text: String) -> String {
        text.replacing(pastedBlock) { String($0.output.1) }
    }

    public static func split<Source: StringProtocol>(_ source: Source) -> [Self] where Source.SubSequence == Substring {
        let text = source[...]
        var parts: [Self] = []
        var start = text.startIndex
        for match in text.matches(of: pastedBlock) {
            parts += splitImages(text[start..<match.range.lowerBound])
            parts.append(.pasted(match.output.1.trimmingCharacters(in: .newlines)[...]))
            start = match.range.upperBound
        }
        return parts + splitImages(text[start...])
    }

    private static func splitImages(_ text: Substring) -> [Self] {
        var parts: [Self] = []
        var start = text.startIndex
        for match in text.matches(of: imageToken) {
            guard let number = Int(match.output.1) else { continue }

            if start < match.range.lowerBound { parts.append(.text(text[start..<match.range.lowerBound])) }
            parts.append(.image(token: match.output.0, number: number))
            start = match.range.upperBound
        }
        if start < text.endIndex { parts.append(.text(text[start...])) }
        return parts
    }
}

public struct ToolCall: Identifiable, Sendable, Equatable {
    public let use: RemoteEntry
    public let result: RemoteEntry?
    public let issueCount: Int?

    public init(use: RemoteEntry, result: RemoteEntry?, issueCount: Int? = nil) {
        self.use = use
        self.result = result
        self.issueCount = issueCount
    }

    public var mcpServer: String? {
        guard let parts = use.name?.components(separatedBy: "__"), parts.count > 2, parts[0] == "mcp" else { return nil }

        return parts[1]
    }

    public var id: String { use.id }

    public var kind: ToolKind { ToolKind(name: use.name ?? "") }

    public var isBackgroundShell: Bool { kind == .command && result?.text.contains("running in background with ID") == true }

    public var isCard: Bool { kind == .agent || kind == .delegate || isBackgroundShell }

    public var isFailed: Bool { result?.isError == true && kind != .command && movedToBackgroundTask == nil }

    public var movedToBackgroundTask: String? {
        guard result?.isError == true, let text = result?.text else { return nil }

        return text.firstMatch(of: /\[still running\] The command did not finish within its \d+s timeout\. It was NOT killed: it continues as background task ([A-Za-z0-9_-]+)/)?.1.description
    }

    public var isAsyncLaunch: Bool { result?.text.hasPrefix("Async agent launched") == true }

    public var cardTitle: String { use.detail.flatMap { $0.isEmpty ? nil : $0 } ?? use.command.map { String($0.prefix { $0 != "\n" }) } ?? (kind == .agent ? "Agent" : kind == .delegate ? "Delegated task" : "Background shell") }

    public var agentID: String? {
        result?.text.firstMatch(of: /agentId:\s*([A-Za-z0-9_-]+)/).map { String($0.1) }
    }

    public var agentType: String? {
        (try? JSONSerialization.jsonObject(with: Data(use.text.utf8)) as? [String: Any])?["subagent_type"] as? String
    }

    public var stoppedTaskID: String? {
        guard use.name == "TaskStop" else { return nil }

        return (try? JSONSerialization.jsonObject(with: Data(use.text.utf8)) as? [String: Any])?["task_id"] as? String
    }

    public var verb: (past: String, present: String) {
        switch use.name {
        case "Write": ("Wrote", "Writing")
        case "WebSearch": ("Searched the web for", "Searching the web for")
        case "WebFetch": ("Fetched", "Fetching")
        case "ListAgents": ("Listed agents", "Listing agents")
        case "EnterWorktree": ("Entered worktree", "Entering worktree")
        case "ExitWorktree": ("Left worktree", "Leaving worktree")
        case "SendUserFile": ("Sent", "Sending")
        case "Artifact": ("Published", "Publishing")
        case "CronCreate": ("Scheduled", "Scheduling")
        case "CronDelete": ("Cancelled schedule", "Cancelling schedule")
        case "ScheduleWakeup": ("Scheduled a wake-up", "Scheduling a wake-up")
        case "ImageGen": ("Generated an image", "Generating an image")
        default: kind.verb
        }
    }

    public var subject: String {
        if let command = use.command { return String(command.prefix { $0 != "\n" }) }
        if let path = use.filePath { return URL(filePath: path).lastPathComponent }
        if use.name == "WebFetch", let host = use.detail.flatMap(URL.init(string:))?.host() { return host }
        if kind == .delegate { return use.detail ?? "" }
        if let mcpServer { return "\((use.name ?? "").components(separatedBy: "__").last ?? "") on \(mcpServer)" }
        if use.name == "ListAgents" { return "" }
        if use.name == "ImageGen" { return use.detail ?? "" }
        if kind == .other { return (use.name ?? "").components(separatedBy: "__").last ?? "" }
        return kind == .todo || kind == .advisor ? "" : use.detail ?? ""
    }

    public static func summary(of calls: [Self]) -> String {
        let grouped = Dictionary(grouping: calls, by: \.kind)
        let order = calls.map(\.kind).reduce(into: [ToolKind]()) { kinds, kind in
            if !kinds.contains(kind) { kinds.append(kind) }
        }
        let top = order.sorted { grouped[$0, default: []].count > grouped[$1, default: []].count }.prefix(order.count > 3 ? 2 : 3)
        let shown = order.filter(top.contains)
        let rest = calls.count - shown.map { grouped[$0, default: []].count }.reduce(0, +)
        let phrases = shown.map { $0.phrase(for: grouped[$0, default: []]) } + (rest > 0 ? ["performed \(rest) other \(rest == 1 ? "action" : "actions")"] : [])
        let sentence = phrases.count < 3 ? phrases.joined(separator: " and ") : phrases.dropLast().joined(separator: ", ") + ", and " + (phrases.last ?? "")
        return sentence.prefix(1).uppercased() + sentence.dropFirst()
    }
}

public enum ToolKind: Sendable {
    case command, script, read, edit, search, web, agent, delegate, todo, question, skill, advisor, worktree, schedule, file, workflow, mcp, other

    public init(name: String) {
        self = switch name {
        case "Bash", "BashOutput": .command
        case "REPL": .script
        case "Read", "NotebookRead": .read
        case "Edit", "MultiEdit", "Write", "NotebookEdit": .edit
        case "Grep", "Glob": .search
        case "WebSearch", "WebFetch": .web
        case "Agent", "Task": .agent
        case "TodoWrite": .todo
        case "AskUserQuestion": .question
        case "Skill": .skill
        case "advisor": .advisor
        case "EnterWorktree", "ExitWorktree": .worktree
        case "CronCreate", "CronDelete", "ScheduleWakeup": .schedule
        case "SendUserFile", "Artifact": .file
        case "Workflow": .workflow
        case "mcp__berth__delegate_task": .delegate
        case _ where name.hasPrefix("mcp__"): .mcp
        default: .other
        }
    }

    public var icon: String {
        switch self {
        case .command: "terminal"
        case .script: "curlybraces"
        case .read: "eye"
        case .edit: "square.and.pencil"
        case .search: "magnifyingglass"
        case .web: "globe"
        case .agent: "person.2"
        case .delegate: "person.line.dotted.person"
        case .todo: "checklist"
        case .question: "questionmark.bubble"
        case .skill: "sparkles"
        case .advisor: "lightbulb"
        case .worktree: "arrow.triangle.branch"
        case .schedule: "clock"
        case .file: "paperclip"
        case .workflow: "point.3.connected.trianglepath.dotted"
        case .mcp: "puzzlepiece.extension"
        case .other: "hammer"
        }
    }

    public var verb: (past: String, present: String) {
        switch self {
        case .command, .script: ("Ran", "Running")
        case .read: ("Read", "Reading")
        case .edit: ("Edited", "Editing")
        case .search, .web: ("Searched for", "Searching for")
        case .agent: ("Ran agent", "Running agent")
        case .delegate: ("Delegated", "Delegating")
        case .todo: ("Updated the todo list", "Updating the todo list")
        case .question: ("Asked", "Asking")
        case .skill: ("Loaded", "Loading")
        case .advisor: ("Consulted the advisor", "Consulting the advisor")
        case .worktree: ("Switched worktree", "Switching worktree")
        case .schedule: ("Scheduled", "Scheduling")
        case .file: ("Shared", "Sharing")
        case .workflow: ("Ran workflow", "Running workflow")
        case .mcp: ("Called", "Calling")
        case .other: ("Used", "Using")
        }
    }

    public func phrase(for calls: [ToolCall]) -> String {
        let count = self == .edit ? Set(calls.map { $0.use.filePath ?? $0.id }).count : calls.count
        return switch self {
        case .command: "ran \(count) shell \(count == 1 ? "command" : "commands")"
        case .script: "ran \(count) \(count == 1 ? "script" : "scripts")"
        case .read: "read \(count) \(count == 1 ? "file" : "files")"
        case .edit: "edited \(count) \(count == 1 ? "file" : "files")"
        case .search: "searched code \(count == 1 ? "once" : "\(count) times")"
        case .web: "searched the web \(count == 1 ? "once" : "\(count) times")"
        case .agent: "ran \(count) \(count == 1 ? "agent" : "agents")"
        case .delegate: "delegated \(count) \(count == 1 ? "task" : "tasks")"
        case .todo: "updated the todo list"
        case .question: "asked \(count) \(count == 1 ? "question" : "questions")"
        case .skill: "loaded \(count) \(count == 1 ? "skill" : "skills")"
        case .advisor: "consulted the advisor\(count == 1 ? "" : " \(count) times")"
        case .worktree: "switched worktree\(count == 1 ? "" : " \(count) times")"
        case .schedule: "scheduled \(count) \(count == 1 ? "task" : "tasks")"
        case .file: "shared \(count) \(count == 1 ? "file" : "files")"
        case .workflow: "ran \(count) \(count == 1 ? "workflow" : "workflows")"
        case .mcp: "called \(count) \(count == 1 ? "tool" : "tools") on \(Set(calls.compactMap(\.mcpServer)).sorted().joined(separator: ", "))"
        case .other: "used \(count) \(count == 1 ? "tool" : "tools")"
        }
    }
}

public enum LiveCall: Equatable, Sendable {
    case running(String)
    case waiting(String)

    public var id: String {
        switch self {
        case let .running(id), let .waiting(id): id
        }
    }
}

public enum TurnPart: Identifiable, Sendable, Equatable {
    case reply(RemoteEntry)
    case work([ToolCall])
    case cards([ToolCall])

    public var id: String {
        switch self {
        case let .reply(entry): entry.id
        case let .work(calls), let .cards(calls): calls.first?.id ?? ""
        }
    }

    public var isCards: Bool {
        if case .cards = self { true } else { false }
    }

    public var isWork: Bool {
        if case .work = self { true } else { false }
    }
}

public struct FileChanges: Sendable, Equatable {
    public let files: Int
    public let paths: [String]
    public let added: Int?
    public let removed: Int?
}

public struct Turn: Identifiable, Sendable, Equatable {
    var shellDate: Date? { prompt?.name == "bash" ? prompt?.date : nil }

    public let id: String
    public var prompt: RemoteEntry?
    public var parts: [TurnPart] = []
    public var end: Date?
    public var isInterrupted = false
    public var isCompaction = false
    public var notice: RemoteEntry?

    public init(id: String, prompt: RemoteEntry?, parts: [TurnPart] = [], end: Date? = nil, isInterrupted: Bool = false, isCompaction: Bool = false, notice: RemoteEntry? = nil) {
        self.id = id
        self.prompt = prompt
        self.parts = parts
        self.end = end
        self.isInterrupted = isInterrupted
        self.isCompaction = isCompaction
        self.notice = notice
    }

    public var noticeSymbol: String? {
        guard let notice else { return nil }

        return switch notice.command {
        case "task": "checkmark.circle"
        case "peer": "bubble.left.and.bubble.right"
        case "recap": "text.alignleft"
        case "warning": "exclamationmark.triangle"
        case "scheduled": "clock.arrow.circlepath"
        case "killed": "stop.circle"
        case "pull-request": "arrow.triangle.pull"
        default: "info.circle"
        }
    }

    public var openCall: ToolCall? {
        let calls: [ToolCall] = switch parts.last {
        case let .work(calls), let .cards(calls): calls
        default: []
        }
        guard let call = calls.last, call.result == nil else { return nil }

        return call
    }

    public func foldLabel(for calls: [ToolCall], live: ToolCall?, isWaiting: Bool, isFinished: Bool) -> String? {
        guard !isInterrupted, calls.first?.isFailed != true else { return nil }

        if let live {
            return isWaiting ? (live.use.name == "AskUserQuestion" ? "Waiting for your answer" : "Waiting for approval") : "\(live.verb.present) \(live.subject)"
        }
        guard isFinished, parts.count(where: \.isWork) == 1 else { return ToolCall.summary(of: calls) }

        return duration.map { "Worked for \($0.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)))" } ?? "Worked"
    }

    public static func liveScript(in turns: [Self], running: Set<String>) -> ToolCall? {
        guard !running.isEmpty else { return nil }

        for turn in turns.reversed() {
            guard !turn.isInterrupted else { return nil }

            for part in turn.parts.reversed() {
                guard case let .work(calls) = part else { continue }

                if let call = calls.last(where: { call in
                    call.use.name == "REPL" && call.use.toolID.map(running.contains) == true && call.result?.text.hasPrefix("(dispatched") == true
                }) { return call }
            }
        }
        return nil
    }

    public var fileChanges: FileChanges? {
        let edits = parts.flatMap { part -> [ToolCall] in
            guard case let .work(calls) = part else { return [] }

            return calls.filter { $0.kind == .edit && $0.result != nil && $0.result?.isError != true }
        }
        guard !edits.isEmpty else { return nil }

        let lines = { (text: String?) in (text ?? "").split(separator: "\n", omittingEmptySubsequences: false).map(String.init) }
        let counts = edits.map { call -> (added: Int, removed: Int)? in
            if let hunks = call.result?.hunks {
                let rows = hunks.flatMap(\.lines)
                return (rows.count { $0.hasPrefix("+") }, rows.count { $0.hasPrefix("-") })
            }
            guard call.use.name == "Edit", call.use.fullLength == nil, call.use.oldText != nil, call.use.newText != nil else { return nil }

            let difference = lines(call.use.newText).difference(from: lines(call.use.oldText))
            return (difference.insertions.count, difference.removals.count)
        }
        let isCounted = counts.allSatisfy { $0 != nil }
        return FileChanges(
            files: Set(edits.map { $0.use.filePath ?? $0.id }).count,
            paths: edits.compactMap(\.use.filePath).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } },
            added: isCounted ? counts.compactMap(\.self).map(\.added).reduce(0, +) : nil,
            removed: isCounted ? counts.compactMap(\.self).map(\.removed).reduce(0, +) : nil
        )
    }

    public var duration: Duration? {
        guard let start = prompt?.date, let end, end > start else { return nil }

        return .seconds(end.timeIntervalSince(start).rounded())
    }

    // A Code Mode script's inner calls follow its REPL and Poll records as virtual records; the TUI shows those, not the wrapper
    static func scriptsWithInnerCalls(in entries: [RemoteEntry]) -> Set<String> {
        var scripts = Set<String>()
        var current: String?
        for entry in entries {
            if entry.kind == .prompt { current = nil }

            guard entry.kind == .toolUse, let id = entry.toolID else { continue }

            if id.hasPrefix("repl_") || id.hasPrefix("repl-error"), let current {
                scripts.insert(current)
            } else if entry.name == "REPL" {
                current = id
            }
        }
        return scripts
    }

    public static func turns(from allEntries: [RemoteEntry]) -> [Self] {
        let cleared = allEntries.lastIndex { $0.kind == .prompt && $0.command == "/clear" }.map { Array(allEntries[($0 + 1)...]) } ?? allEntries
        let entries = removingAbandonedBranches(from: cleared)
        let hiddenScripts = scriptsWithInnerCalls(in: entries)
        let results = Dictionary(entries.filter { $0.kind == .toolResult }.compactMap { entry in entry.toolID.map { ($0, entry) } }) { _, last in last }
        var turns: [Self] = []
        append(entries, to: &turns, hiddenScripts: hiddenScripts, results: results, issues: newIssues(in: entries))
        return turns
    }

    // A diagnostics record follows the edit that caused it, so each counts towards the latest edit of its file
    static func newIssues(in entries: [RemoteEntry]) -> [String: Int] {
        var lastEdit: [String: String] = [:]
        var issues: [String: Int] = [:]
        for entry in entries {
            if entry.kind == .prompt { lastEdit = [:] }

            if entry.kind == .toolUse, ToolKind(name: entry.name ?? "") == .edit, let path = entry.filePath { lastEdit[path] = entry.id }

            if entry.kind == .toolResult, entry.name == "diagnostics", let path = entry.filePath, let id = lastEdit[path], let count = entry.issueCount { issues[id, default: 0] += count }
        }
        return issues
    }

    public static func id(matching snippet: RemoteSnippet, in turns: [Self]) -> String? {
        let normalised = { (text: String) in
            text.replacing(/\*\*|`/, with: "").replacing(/\s+/, with: " ").trimmingCharacters(in: CharacterSet(charactersIn: "… "))
        }
        let needle = normalised(snippet.text)
        guard !needle.isEmpty else { return nil }

        return turns.last { turn in
            let replies = turn.parts.compactMap { part -> String? in
                guard case let .reply(entry) = part else { return nil }

                return entry.text
            }
            return (replies + [turn.prompt?.text].compactMap(\.self)).contains { normalised($0).contains(needle) }
        }?.id
    }

    public static func continuing(_ turns: [Self], with entries: [RemoteEntry]) -> [Self]? {
        // Tool records can change earlier turns by resolving a result or revealing a script's inner calls.
        guard entries.allSatisfy({ $0.kind == .prompt && $0.command != "/clear" || $0.kind == .reply }) else { return nil }

        // A prompt sharing a parent with an earlier prompt is a rewind or an edit, which can hide the branch it replaced.
        let parents = Set(turns.compactMap { $0.prompt?.parentID })
        guard !entries.contains(where: { $0.kind == .prompt && $0.parentID.map(parents.contains) == true }) else { return nil }

        var turns = turns
        append(entries, to: &turns, hiddenScripts: [], results: [:])
        return turns
    }

    // A rewind or an edit-and-resend writes a second typed prompt under the same parent and leaves the first branch in the file.
    // Parallel tool calls fork the chain too, so only a typed prompt's subtree is hidden, and only when it is one unbroken run of entries
    // that ends where its later sibling starts and has no descendant after it. A broken chain (a parent in another chunk) keeps everything.
    static func removingAbandonedBranches(from entries: [RemoteEntry]) -> [RemoteEntry] {
        var firstIndex: [String: Int] = [:]
        var promptsByParent: [String: [String]] = [:]
        for (index, entry) in entries.enumerated() {
            guard let record = entry.recordID, firstIndex[record] == nil else { continue }

            firstIndex[record] = index
            let isTypedPrompt = entry.kind == .prompt && !entry.text.hasPrefix("[Request interrupted by user")
            if isTypedPrompt, let parent = entry.parentID { promptsByParent[parent, default: []].append(record) }
        }
        var hidden = Set<String>()
        for siblings in promptsByParent.values {
            for (earlier, later) in zip(siblings, siblings.dropFirst()) {
                guard let start = firstIndex[earlier], let next = firstIndex[later], let branch = branch(rootedAt: earlier, from: start, endingAt: next, in: entries) else { continue }

                hidden.formUnion(branch)
            }
        }
        return hidden.isEmpty ? entries : entries.filter { $0.recordID.map { !hidden.contains($0) } ?? true }
    }

    private static func branch(rootedAt root: String, from start: Int, endingAt end: Int, in entries: [RemoteEntry]) -> Set<String>? {
        var records: Set = [root]
        for index in start..<entries.count {
            guard let record = entries[index].recordID else {
                if index < end { return nil }

                continue
            }

            let isChild = entries[index].parentID.map(records.contains) == true
            if records.contains(record) { continue }

            if isChild, index >= end { return nil }

            if isChild { records.insert(record) } else if index < end { return nil }
        }
        return records
    }

    private static func append(_ entries: [RemoteEntry], to turns: inout [Self], hiddenScripts: Set<String>, results: [String: RemoteEntry], issues: [String: Int] = [:]) {
        for entry in entries {
            if entry.kind == .toolResult, entry.name == "diagnostics" { continue }

            if entry.kind == .toolResult, entry.name == "compaction" {
                turns.append(Self(id: entry.id, prompt: nil, end: entry.date, isCompaction: true))
                continue
            }
            if entry.kind == .toolResult, entry.name == "notice" {
                turns.append(Self(id: entry.id, prompt: nil, end: entry.date, notice: entry))
                continue
            }
            if entry.kind == .toolResult, entry.name == "slash-output" {
                let index = if let invocation = entry.command {
                    turns.lastIndex { $0.prompt?.name == "slash" && $0.prompt?.text == invocation }
                } else {
                    turns.indices.last
                }
                if let index, turns[index].prompt?.name == "slash" { turns[index].prompt?.shellOutput = entry.text }
                continue
            }
            if entry.kind == .toolResult, entry.name == "bash-output" {
                let index = turns.lastIndex { $0.prompt?.name == "bash" && $0.id == entry.parentID } ?? turns.indices.last
                guard let index, var prompt = turns[index].prompt, prompt.name == "bash" else { continue }

                prompt.shellOutput = entry.text
                prompt.shellError = entry.detail
                turns[index].prompt = prompt
                continue
            }

            let isInterruption = entry.kind == .prompt && entry.name != "bash" && entry.text.hasPrefix("[Request interrupted by user")
            if entry.kind == .prompt, !isInterruption {
                turns.append(Self(id: entry.id, prompt: entry, end: entry.date))
                continue
            }

            if turns.isEmpty { turns.append(Self(id: entry.id, prompt: nil)) }
            let last = turns.count - 1
            turns[last].end = entry.date ?? turns[last].end
            turns[last].isInterrupted = turns[last].isInterrupted || isInterruption
            if entry.kind == .reply { turns[last].parts.append(.reply(entry)) }
            guard entry.kind == .toolUse, entry.name != "Poll", entry.name != "ToolSearch", entry.toolID.map({ !hiddenScripts.contains($0) }) != false else { continue }

            let call = ToolCall(use: entry, result: entry.toolID.flatMap { results[$0] }, issueCount: issues[entry.id])
            switch turns[last].parts.last {
            case let .work(calls)? where !call.isCard && !call.isFailed && calls.last?.isFailed != true:
                turns[last].parts[turns[last].parts.count - 1] = .work(calls + [call])
            case let .cards(calls)? where call.isCard:
                turns[last].parts[turns[last].parts.count - 1] = .cards(calls + [call])
            default:
                turns[last].parts.append(call.isCard ? .cards([call]) : .work([call]))
            }
        }
    }
}
