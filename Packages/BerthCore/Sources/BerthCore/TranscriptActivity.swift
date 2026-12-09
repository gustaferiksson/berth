import Foundation

public struct SessionCost: Sendable, Equatable {
    public let usd: Double
    public let linesAdded: Int
    public let linesRemoved: Int
    public let isPartial: Bool
}

public struct TranscriptActivity: Sendable {
    struct Launch: Sendable {
        let tool: String
        let title: String
        let started: Date
        var deadline: Date?
        var command: String?
        var agentType: String?
        var output: String?
        var toolUseID: String?
        var prompt: String?
        var requestsBackground = false
        var endsWithProcess = false
        var detached = false
    }

    struct Reply: Sendable {
        let model: String
        var tokens: Int?
        let date: Date
    }

    static let tools = ["Agent", "Task", "Bash", "Monitor", "SendMessage", "TaskStop", "REPL"]
    static let agentTools: Set<String> = ["Agent", "Task"]
    static let toolNames = tools.map { Array(#""name":"\#($0)""#.utf8) }
    static let resultKey = Array(#""tool_use_id":""#.utf8)
    static let virtualLaunchKeys = [#""agentId":""#, #""resumedAgentId":""#, #""backgroundTaskId":""#, #""taskId":""#, #""task_type":""#].map { Array($0.utf8) }
    static let movedToBackground = Array("was moved to the background (ID: ".utf8)
    static let bashInput = Array("<bash-input>".utf8)
    static let scriptMarkers = ["repl-eval", "went on as task"].map { Array($0.utf8) }
    static let chunkBytes = 4 << 20
    static let maxLineBytes = 1 << 20
    static let maxCompactionSearchBytes = 64 << 20
    static let compactionMarker = Data(#""subtype":"compact_boundary""#.utf8)
    static let assistantType = Array(#""type":"assistant""#.utf8)
    static let sidechain = Array(#""isSidechain":true"#.utf8)
    static let syntheticModel = Array(#""model":"<synthetic>""#.utf8)
    static let toolUse = Array(#""type":"tool_use""#.utf8)
    static let taskNotification = Array("<task-notification>".utf8)
    static let compactBoundary = Array(#""compact_boundary""#.utf8)
    static let requestPrefix = Array(#"{"type":"api-request","#.utf8)
    static let mainThreadSources = [#""querySource":"repl_main_thread"#, #""querySource":"main_thread"#].map { Array($0.utf8) }
    static let requestEffort = Array(#""output_config":{"effort":""#.utf8)
    static let permissionModePrefix = Array(#"{"type":"permission-mode","#.utf8)
    static let costStatePrefix = Array(#"{"type":"cost-state","#.utf8)
    static let permissionModeKey = Array(#""permissionMode":""#.utf8)

    public private(set) var end = 0
    var pending: [String: Launch] = [:]
    var running: [String: Launch] = [:]
    var ended: [String: Date] = [:]
    var lastBashInput: String?
    var agentTitles: [String: String] = [:]
    var agentTypes: [String: String] = [:]
    var reply: Reply?
    var compactions = 0
    var lastCompaction: Date?
    var effort: String?
    public private(set) var permissionMode: String?
    public private(set) var permissionModeRecords = 0
    public private(set) var cost: SessionCost?

    var commandWatch: PullRequestWatch?
    var watchEndedAt = Date.distantPast
    var watchBranch: String?
    var watchWorktree: String?
    private let watchOnly: Bool
    private let keepsTaskHistory: Bool
    private let scope: Scope
    var taskHistory: [String: SessionBackgroundTask] = [:]
    var earlyTaskCompletions: [String: TaskCompletion] = [:]

    public enum Scope: Sendable {
        case wholeSession
        case sinceLastCompaction
    }

    public init(watchOnly: Bool = false, keepsTaskHistory: Bool = false, scope: Scope = .wholeSession) {
        self.watchOnly = watchOnly
        self.keepsTaskHistory = keepsTaskHistory
        self.scope = scope
    }

    public mutating func read(_ url: URL) {
        guard let handle = try? FileHandle(forReadingFrom: url), let size = try? handle.seekToEnd() else { return }

        defer { try? handle.close() }
        if Int(size) < end { self = Self(watchOnly: watchOnly, keepsTaskHistory: keepsTaskHistory, scope: scope) }
        if end == 0, scope == .sinceLastCompaction { end = Self.lastCompactionOffset(in: handle, size: Int(size)) }
        guard (try? handle.seek(toOffset: UInt64(end))) != nil else { return }

        var buffer = Data()
        while autoreleasepool(invoking: { readChunk(from: handle, into: &buffer) }) {}
    }

    // Without a pool per chunk, a long scan holds every chunk and parsed record until the thread idles
    private mutating func readChunk(from handle: FileHandle, into buffer: inout Data) -> Bool {
        guard let chunk = try? handle.read(upToCount: Self.chunkBytes), !chunk.isEmpty else { return false }

        buffer.append(chunk)
        let consumed = apply(buffer)
        end += consumed
        buffer = Data(buffer.dropFirst(consumed))
        return true
    }

    public func tasks(of live: LiveSession?, now: Date, progress: [String: AgentLog] = [:], isProcessGone: (URL) -> Bool = { _ in false }, isFinished: (String) -> Bool) -> [RemoteTask] {
        guard let live, let status = live.status, let startedAt = live.startedAt.map({ Date(timeIntervalSince1970: $0 / 1000) }) else { return [] }

        let background = running.filter { id, launch in
            launch.started >= startedAt
                && launch.deadline.map { now < $0 } ?? true
                && !(launch.tool == "Bash" && !launch.detached && status == "idle")
                && !(launch.endsWithProcess && launch.output.flatMap { Self.taskOutputFile($0, id: id) }.map(isProcessGone) == true)
                && !(Self.agentTools.contains(launch.tool) && isFinished(id))
        }
        let foreground = ["busy", "waiting"].contains(status) ? pending.filter { Self.agentTools.contains($0.value.tool) && $0.value.started >= startedAt } : [:]
        return background.merging(foreground) { first, _ in first }
            .map { id, launch in
                RemoteTask(id: id, kind: Self.agentTools.contains(launch.tool) ? RemoteTask.agent : launch.tool == "Bash" || launch.tool == "REPL" ? RemoteTask.shell : RemoteTask.monitor, title: launch.title, started: launch.started, command: launch.command, agentType: launch.agentType, toolCount: progress[id]?.toolCount, tokens: progress[id]?.tokens, call: progress[id]?.calls.last)
            }
            .sorted { ($0.started, $0.id) < ($1.started, $1.id) }
    }

    public var runningAgentIDs: [String] {
        running.filter { Self.agentTools.contains($0.value.tool) }.map(\.key)
    }

    public var runningScripts: Set<String> {
        Set(running.values.lazy.filter { $0.tool == "REPL" }.compactMap(\.toolUseID))
    }

    public func outputFile(of task: String) -> URL? {
        guard let path = running[task]?.output else { return nil }

        return Self.taskOutputFile(path, id: task)
    }

    public var model: String? {
        reply?.model
    }

    public func context(window: Int?) -> RemoteContext? {
        guard let reply else { return nil }

        let fits = window.map { reply.tokens ?? 0 <= $0 } ?? false
        var context = RemoteContext(model: reply.model, tokens: reply.tokens, window: fits ? window : nil, date: reply.date, compactions: compactions, lastCompaction: lastCompaction, effort: effort)
        context.costUSD = cost?.usd
        context.linesAdded = cost?.linesAdded
        context.linesRemoved = cost?.linesRemoved
        context.isCostPartial = cost?.isPartial
        return context
    }

    public static func catalogModel(_ model: String, catalogs: [Data]) -> (window: Int?, name: String?) {
        let entries = catalogs
            .compactMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            .sorted { $0["fetchedAt"] as? Double ?? 0 > $1["fetchedAt"] as? Double ?? 0 }
            .lazy
            .flatMap { (($0["catalog"] as? [String: Any])?["config"] as? [String: Any])?["models"] as? [[String: Any]] ?? [] }
            .filter { $0["id"] as? String == model }
        return (entries.compactMap { ($0["runtime"] as? [String: Any])?["max_input_tokens"] as? Int }.first, entries.compactMap { $0["name"] as? String }.first)
    }

    @discardableResult
    mutating func apply(_ data: Data) -> Int {
        data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return 0 }

            var replies: [Data] = []
            var start = 0
            while start < buffer.count, let newline = memchr(base + start, 0x0A, buffer.count - start) {
                let line = UnsafeRawBufferPointer(rebasing: buffer[start..<base.distance(to: newline)])
                start = base.distance(to: newline) + 1
                guard line.count <= Self.maxLineBytes else { continue }

                let find = { (pattern: [UInt8]) in memmem(line.baseAddress, line.count, pattern, pattern.count) }
                if line.starts(with: Self.requestPrefix) {
                    if !watchOnly, Self.mainThreadSources.contains(where: { find($0) != nil }), let found = find(Self.requestEffort) {
                        effort = Self.level(at: UnsafeRawBufferPointer(rebasing: line[(line.baseAddress!.distance(to: found) + Self.requestEffort.count)...]))
                    }
                    continue
                }
                let watches = Self.watchMarkers.contains { find($0) != nil } || watchBranch.map { branch in
                    guard let value = find(Self.branchKey) else { return false }

                    let offset = line.baseAddress!.distance(to: value) + Self.branchKey.count
                    return !line[offset...].starts(with: (branch + "\"").utf8)
                } ?? false
                guard !watchOnly || watches else { continue }

                if !watchOnly, line.starts(with: Self.costStatePrefix) {
                    if let record = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], let usd = record["totalCostUSD"] as? Double {
                        cost = SessionCost(usd: usd, linesAdded: record["totalLinesAdded"] as? Int ?? 0, linesRemoved: record["totalLinesRemoved"] as? Int ?? 0, isPartial: record["hasUnknownModelCost"] as? Bool ?? false)
                    }
                    continue
                }
                if !watchOnly, line.starts(with: Self.permissionModePrefix) {
                    if let found = find(Self.permissionModeKey) {
                        let value = UnsafeRawBufferPointer(rebasing: line[(line.baseAddress!.distance(to: found) + Self.permissionModeKey.count)...])
                        permissionMode = String(decoding: value.prefix { $0 != UInt8(ascii: "\"") }, as: UTF8.self)
                        permissionModeRecords += 1
                    }
                    continue
                }
                if !watchOnly, let found = find(SessionPicker.effortConfirmation) {
                    effort = Self.level(at: UnsafeRawBufferPointer(rebasing: line[(line.baseAddress!.distance(to: found) + SessionPicker.effortConfirmation.count)...])) ?? effort
                    continue
                }
                let isReply = !watchOnly && find(Self.assistantType) != nil && find(Self.sidechain) == nil && find(Self.syntheticModel) == nil
                if isReply { replies.append(Data(line)) }
                let resultID = watchOnly ? nil : find(Self.resultKey).map { found in
                    String(decoding: UnsafeRawBufferPointer(rebasing: line[(line.baseAddress!.distance(to: found) + Self.resultKey.count)...]).prefix { $0 != UInt8(ascii: "\"") }, as: UTF8.self)
                }
                let resolvesLaunch = resultID.map { pending[$0] != nil } ?? false
                guard watches || isReply && find(Self.toolUse) != nil && Self.toolNames.contains(where: { find($0) != nil })
                    || find(Self.compactBoundary) != nil
                    || !watchOnly && (find(Self.movedToBackground) != nil || find(Self.bashInput) != nil || Self.scriptMarkers.contains { find($0) != nil })
                    || resolvesLaunch
                    || resultID?.hasPrefix("repl_") == true && Self.virtualLaunchKeys.contains(where: { find($0) != nil }),
                    let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                    object["isSidechain"] as? Bool != true,
                    let date = (object["timestamp"] as? String).flatMap({ try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse($0) })
                else { continue }

                if object["type"] as? String == "system", object["subtype"] as? String == "compact_boundary" {
                    note(replies)
                    replies = []
                    compactions += 1
                    lastCompaction = date
                    reply?.tokens = nil
                }
                if watches { updateWatch(object, at: date) }
                if !watchOnly {
                    launch(object, at: date)
                    resolve(object, at: date)
                    adoptMovedShell(object, at: date)
                    if Self.scriptMarkers.contains(where: { find($0) != nil }) { endScripts(object, at: date) }
                }
                if find(Self.taskNotification) != nil { endNotified(object, at: date) }
            }
            note(replies)
            return start
        }
    }

    // Claude Code resumes from the last compact boundary, so everything before it is history
    static func lastCompactionOffset(in handle: FileHandle, size: Int) -> Int {
        let overlap = 64 << 10
        var upper = size
        while upper > 0, size - upper < maxCompactionSearchBytes {
            let lower = max(0, upper - chunkBytes)
            guard (try? handle.seek(toOffset: UInt64(lower))) != nil, let chunk = try? handle.read(upToCount: upper - lower) else { return 0 }

            if let hit = chunk.range(of: compactionMarker, options: .backwards) {
                if let newline = chunk[..<hit.lowerBound].lastIndex(of: UInt8(ascii: "\n")) { return lower + chunk.distance(from: chunk.startIndex, to: newline) + 1 }
                if lower == 0 { return 0 }
            }
            if lower == 0 { return 0 }

            upper = lower + overlap
        }
        guard size > maxCompactionSearchBytes, (try? handle.seek(toOffset: UInt64(size - maxCompactionSearchBytes))) != nil, let chunk = try? handle.read(upToCount: chunkBytes),
              let newline = chunk.firstIndex(of: UInt8(ascii: "\n"))
        else { return 0 }

        return size - maxCompactionSearchBytes + chunk.distance(from: chunk.startIndex, to: newline) + 1
    }

    static func level(at text: UnsafeRawBufferPointer) -> String? {
        let word = String(decoding: text.prefix { $0 >= UInt8(ascii: "a") && $0 <= UInt8(ascii: "z") }, as: UTF8.self)
        return EffortLevel(rawValue: word) == nil ? nil : word
    }

    mutating func note(_ replies: [Data]) {
        for line in replies.reversed() {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  object["type"] as? String == "assistant",
                  let message = object["message"] as? [String: Any],
                  let model = message["model"] as? String,
                  let usage = message["usage"] as? [String: Any],
                  let date = (object["timestamp"] as? String).flatMap({ try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse($0) })
            else { continue }

            let tokens = ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"].compactMap { usage[$0] as? Int }.reduce(0, +)
            guard tokens > 0 else { continue }

            reply = Reply(model: model, tokens: tokens, date: date)
            return
        }
    }

    mutating func launch(_ object: [String: Any], at date: Date) {
        guard object["type"] as? String == "assistant", let blocks = (object["message"] as? [String: Any])?["content"] as? [[String: Any]] else { return }

        for block in blocks where block["type"] as? String == "tool_use" {
            guard let id = block["id"] as? String, let tool = block["name"] as? String, Self.tools.contains(tool) else { continue }

            let input = block["input"] as? [String: Any] ?? [:]
            let title = ["description", "summary", "command"].lazy.compactMap { input[$0] as? String }.first ?? tool
            pending[id] = Launch(
                tool: tool,
                title: title,
                started: date,
                command: input[tool == "TaskStop" ? "task_id" : "command"] as? String,
                agentType: input["subagent_type"] as? String,
                toolUseID: id,
                prompt: keepsTaskHistory ? (input["prompt"] as? String).map { String($0.prefix(16 << 10)) } : nil,
                requestsBackground: input["run_in_background"] as? Bool == true
            )
        }
    }

    mutating func resolve(_ object: [String: Any], at date: Date) {
        guard object["type"] as? String == "user", let blocks = (object["message"] as? [String: Any])?["content"] as? [[String: Any]] else { return }

        let result = object["toolUseResult"] as? [String: Any] ?? [:]
        for block in blocks where block["type"] as? String == "tool_result" {
            guard let id = block["tool_use_id"] as? String,
                  var launch = pending.removeValue(forKey: id) ?? Self.replLaunch(id: id, result: result, at: date)
            else { continue }

            launch.toolUseID = id
            let isAgent = Self.agentTools.contains(launch.tool)
            let isError = block["is_error"] as? Bool == true
            let hasTaskOutput = isAgent || launch.tool == "Bash" || launch.tool == "REPL"
            let content = hasTaskOutput ? block["content"] as? String ?? (block["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n") : ""
            if isError {
                if keepsTaskHistory, isAgent || launch.requestsBackground {
                    taskHistory[id] = launch.backgroundTask(id: id, status: .failed, result: content)
                }
                continue
            }

            if launch.tool == "TaskStop", let task = result["task_id"] as? String ?? result["shell_id"] as? String ?? launch.command {
                end(task, at: date)
                if keepsTaskHistory { finishTask(task, completion: TaskCompletion(status: .stopped, path: nil, result: nil, command: result["command"] as? String), at: date) }
            } else if isAgent, result["isAsync"] as? Bool == true || result["status"] as? String == "async_launched", let agent = result["agentId"] as? String {
                agentTitles[agent] = launch.title
                agentTypes[agent] = launch.agentType
                start(agent, launch)
            } else if launch.tool == "SendMessage", let agent = result["resumedAgentId"] as? String {
                start(agent, Launch(tool: "Agent", title: agentTitles[agent] ?? launch.title, started: launch.started, agentType: agentTypes[agent], toolUseID: id, prompt: taskHistory[agent]?.prompt))
            } else if launch.tool == "Bash", let task = (result["backgroundTaskId"] as? String)
                ?? (keepsTaskHistory && launch.requestsBackground ? content.firstMatch(of: /^Command running in background with ID:? ([A-Za-z0-9_-]+)/)?.1.description : nil) {
                launch.output = (result["outputFile"] as? String) ?? content.firstMatch(of: /written to:? (\/[^\s;]+?)\.?(?:\s|;|$)/)?.1.description
                launch.endsWithProcess = true
                start(task, launch)
            } else if keepsTaskHistory, isAgent {
                let agent = (result["agentId"] as? String) ?? content.firstMatch(of: /agentId:\s*([A-Za-z0-9_-]+)/)?.1.description
                taskHistory[id] = launch.backgroundTask(id: id, agentID: agent, status: .completed, result: content)
            } else if launch.tool == "REPL", let eval = content.firstMatch(of: /^\(dispatched #(\d+)\)/)?.1 {
                start("eval-\(eval)", launch)
            } else if launch.tool == "Monitor", let task = result["taskId"] as? String {
                let timeout = result["persistent"] as? Bool == true ? nil : result["timeoutMs"] as? Double
                start(task, Launch(tool: launch.tool, title: launch.title, started: launch.started, deadline: timeout.map { launch.started + $0 / 1000 }, command: launch.command))
            }
        }
    }

    mutating func adoptMovedShell(_ object: [String: Any], at date: Date) {
        guard object["type"] as? String == "user", let text = (object["message"] as? [String: Any])?["content"] as? String else { return }

        if let input = text.wholeMatch(of: /(?s)\s*<bash-input>(.*)<\/bash-input>\s*/) {
            lastBashInput = input.1.trimmingCharacters(in: .whitespacesAndNewlines)
            return
        }
        guard let moved = text.firstMatch(of: /<bash-stdout>Command did not complete within its \d+s timeout and was moved to the background \(ID: ([A-Za-z0-9_-]+)\)\. Output is being written to:? (\/[^\s<]+?)\.?(?:\s|<|$)/) else { return }

        let command = lastBashInput
        start(String(moved.1), Launch(tool: "Bash", title: command ?? "Background shell", started: date, command: command, output: String(moved.2), endsWithProcess: true))
    }

    static func replLaunch(id: String, result: [String: Any], at date: Date) -> Launch? {
        guard id.hasPrefix("repl_") else { return nil }

        let title = result["description"] as? String ?? result["title"] as? String
        if result["isAsync"] as? Bool == true || result["status"] as? String == "async_launched", result["agentId"] != nil {
            let prompt = result["prompt"] as? String ?? result["command"] as? String
            return Launch(tool: "Agent", title: title ?? "Agent", started: date, agentType: result["subagent_type"] as? String, prompt: prompt.map { String($0.prefix(16 << 10)) })
        }
        if result["resumedAgentId"] != nil {
            return Launch(tool: "SendMessage", title: "Agent", started: date)
        }
        if result["backgroundTaskId"] != nil {
            let command = result["command"] as? String
            return Launch(tool: "Bash", title: title ?? command ?? "Background shell", started: date, command: command)
        }
        if result["task_id"] != nil, result["task_type"] != nil {
            return Launch(tool: "TaskStop", title: "TaskStop", started: date, command: result["task_id"] as? String)
        }
        if result["taskId"] != nil {
            return Launch(tool: "Monitor", title: title ?? "Monitor", started: date)
        }
        return nil
    }

    static func carriedText(_ object: [String: Any]) -> String {
        let type = object["type"] as? String
        let attachment = object["attachment"] as? [String: Any]
        let carried: Any? = if type == "queue-operation", object["operation"] as? String == "enqueue" {
            object["content"]
        } else if type == "user", (object["origin"] as? [String: Any])?["kind"] as? String == "task-notification" {
            (object["message"] as? [String: Any])?["content"]
        } else if type == "attachment", attachment?["type"] as? String == "queued_command" {
            attachment?["prompt"]
        } else if type == "attachment", attachment?["type"] as? String == "poll_events" {
            (attachment?["envelopes"] as? [String])?.joined(separator: "\n")
        } else {
            nil
        }
        return carried as? String ?? (carried as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    mutating func endScripts(_ object: [String: Any], at date: Date) {
        let blocks = (object["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
        let results = blocks.filter { $0["type"] as? String == "tool_result" }.map { block in
            block["content"] as? String ?? (block["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        let text = ([Self.carriedText(object)] + results).joined(separator: "\n")
        for event in text.matches(of: /<event\s[^>]*kind="repl-eval"[^>]*>/) {
            guard let eval = event.0.firstMatch(of: /eval="(\d+)"/)?.1 else { continue }

            end("eval-\(eval)", at: date)
        }
        for stop in text.matches(of: /Successfully stopped task: ([A-Za-z0-9_-]+)/) {
            let id = String(stop.1)
            end(id, at: date)
            if keepsTaskHistory { finishTask(id, completion: TaskCompletion(status: .stopped, path: nil, result: nil, command: nil), at: date) }
        }
        for shell in text.matches(of: /(?:went on as task|continues as background task) ([A-Za-z0-9_-]+), (?:writing to|and its output streams to) (\/[^\s,]+?\.output)/) {
            start(String(shell.1), Launch(tool: "Bash", title: "Background shell", started: date, output: String(shell.2), endsWithProcess: true, detached: true))
        }
    }

    mutating func endNotified(_ object: [String: Any], at date: Date) {
        let text = Self.carriedText(object)

        for envelope in text.components(separatedBy: "<task-notification>").dropFirst() {
            let notification = envelope.components(separatedBy: "</task-notification>").first ?? envelope
            if let terminal = notification.firstMatch(of: /(?i)(?:PR|pull request)\s+#?([0-9]+)\s+(?:was |has been |is )?(?:merged|closed)\b/),
               let number = Int(terminal.1), commandWatch?.number == number {
                stopWatch(at: date)
            }
            guard !watchOnly, notification.contains("<status>") || notification.contains(/<event>\s*\[Monitor (expired|timed out)/) else { continue }

            for match in notification.matches(of: /<task-id>([^<]*)<\/task-id>/) {
                let id = String(match.1)
                if keepsTaskHistory, let completion = TaskCompletion(notification) {
                    finishTask(id, completion: completion, at: date)
                }
                end(id, at: date)
            }
        }
    }

    mutating func start(_ id: String, _ launch: Launch) {
        let reusesID = Self.agentTools.contains(launch.tool)
        let isActive = ended[id].map { (reusesID || launch.tool == "REPL") && $0 < launch.started } ?? true
        if keepsTaskHistory, reusesID || launch.tool == "Bash" {
            taskHistory[id] = launch.backgroundTask(id: id, agentID: reusesID ? id : nil, status: isActive ? .running : .finished)
            if let early = earlyTaskCompletions.removeValue(forKey: id), !isActive {
                finishTask(id, completion: early, at: launch.started)
            }
        }
        guard isActive else { return }

        running[id] = launch
    }

    mutating func end(_ id: String, at date: Date) {
        ended[id] = max(ended[id] ?? .distantPast, date)
        guard let launch = running[id], launch.started <= date else { return }

        running[id] = nil
    }
}
