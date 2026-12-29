#if DEBUG
import AppKit
import BerthCore
import Foundation
import GhosttyTerminal
import SQLite3

@MainActor
enum ConversationProbe {
    static var statusRowTop: CGFloat?
    static var scrollMetrics: ConversationScrollState.Viewport?
    static var visibleRows = 0
    static var arrangements = 0
    static var scrollToTurnBottom: ((String) -> Void)?
    static var loadEarlier: (() async -> Void)?
    static var scrollToTop: (() -> Void)?
    static var scrollToLatest: (() -> Void)?
    static var pausesAutoLoad = false
    static var clickAgent: (() -> Void)?
    static var expandTasks: (() -> Void)?
    static var taskRows: [String: CGRect] = [:]
}

extension Snapshot {
    static let conversationFolder = "/private/tmp/berth-conversation-fixture"
    static let conversationSession = "conversation-fixture"

    private static let codexConversationSession = "5b34c260-0c36-4721-bcfa-d56c78a9ce31"
    private static let codexConversationChild = "e6883ec6-0344-4bec-8511-cf586a4e2efc"
    private static let antigravityConversationSession = "84e5a613-4820-4b2d-be3b-dccc8af5c471"
    private static var showsEmptyConversation: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationEmpty") }
    private static var showsForegroundAgent: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationForegroundAgent") }
    private static var advisorFixture: String? { UserDefaults.standard.string(forKey: "snapshotConversationAdvisor") }
    private static var showsWorktrees: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationWorktrees") }
    private static var showsApiError: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationApiError") }
    private static var showsTools: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationTools") }
    private static var showsQuotes: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationQuotes") }
    private static var showsLongCode: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationLongCode") }
    private static var showsWideTable: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationWideTable") }
    private static var showsQueuedScript: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationScriptQueued") }
    private static var settlesQueuedScript: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationScriptSettled") }
    private static var showsCodexApproval: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationCodexApproval") }
    private static var showsAntigravityTasks: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationAntigravityTasks") }
    private static var showsCodexTasks: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationCodexTasks") }
    private static var showsAntigravityApproval: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationAntigravityApproval") }
    private static var showsAntigravityError: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationAntigravityError") }
    private static var showsSlashCommands: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationSlashCommands") }
    private static var showsSlashRows: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationSlashRows") }
    private static var showsNotices: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationNotices") }
    private static var showsShellCompletions: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationShellCompletions") }
    private static var showsShellFileCompletion: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationShellFile") }
    private static var delegateView: String? { UserDefaults.standard.string(forKey: "snapshotConversationDelegate") }
    private static var showsDelegates: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationDelegates") || delegateView == "parent" }
    private static var showsDelegateTrust: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationDelegatesTrust") }
    private static let delegateTabs: [(id: UUID, agent: Agent)] = [
        (UUID(uuidString: "C0DE0001-0000-4000-8000-000000000001") ?? UUID(), .codex),
        (UUID(uuidString: "A6A60002-0000-4000-8000-000000000002") ?? UUID(), .antigravity),
        (UUID(uuidString: "C1A0D003-0000-4000-8000-000000000003") ?? UUID(), .claude),
    ]
    private static let delegateTitles = ["Recount the invoice totals", "Check the export in the browser", "Review the CSV column docs"]

    private nonisolated(unsafe) static var tineStub: TineStubServer?
    private nonisolated(unsafe) static var processShell: Process?
    private static var usesCodexConversation: Bool {
        showsCodexApproval || showsCodexTasks || UserDefaults.standard.string(forKey: "snapshotConversationAgent") == "codex"
    }

    private static var usesAntigravityConversation: Bool {
        showsAntigravityApproval || showsAntigravityTasks || showsAntigravityError || UserDefaults.standard.string(forKey: "snapshotConversationAgent") == "antigravity"
    }

    private static var conversationStart: Date { Date.now.addingTimeInterval(-420) }

    private static func startTineStub() {
        guard !UserDefaults.standard.bool(forKey: "snapshotTineReal") else {
            let socket = (getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? "") + "/.local/share/tine/tine.sock"
            UserDefaults.standard.register(defaults: ["snapshotTineSocket": socket, ConversationShellCompleter.enabledKey: true])
            return
        }

        if showsShellFileCompletion {
            startFileTineStub()
            return
        }

        let items = [
            ("checkout", "Switch branches or restore working tree files", "subcommand", false, "checkout "),
            ("cherry-pick", "Apply the changes from existing commits", "subcommand", false, "cherry-pick "),
            ("clean", "Remove untracked files from the working tree", "subcommand", true, "clean "),
            ("changelog.md", "", "file", false, "changelog.md "),
            ("git checkout main", "", "history", false, "git checkout main "),
        ]
        let json = items.map { name, description, kind, dangerous, text in
            #"{"name":"\#(name)","description":"\#(description)","kind":"\#(kind)","dangerous":\#(dangerous),"matches":[0,1],"edit":{"start":4,"end":6,"text":"\#(text)","cursor":\#(4 + text.utf16.count)}}"#
        }
        let path = "/tmp/berth-tine-\(ProcessInfo.processInfo.processIdentifier).sock"
        let stub = TineStubServer(path: path) { _ in #"{"version":1,"pending":false,"items":[\#(json.joined(separator: ","))]}"# }
        do { try stub.start() } catch {
            FileHandle.standardError.write(Data("snapshot: could not start the fake tine socket: \(error)\n".utf8))
            exit(1)
        }

        tineStub = stub
        UserDefaults.standard.register(defaults: ["snapshotTineSocket": path, ConversationShellCompleter.enabledKey: true])
    }

    private static func startFileTineStub() {
        let path = "/tmp/berth-tine-\(ProcessInfo.processInfo.processIdentifier).sock"
        let stub = TineStubServer(path: path) { wire in
            let parts = wire.split(separator: "\u{1f}", omittingEmptySubsequences: false)
            let line = parts.last.map(String.init) ?? ""
            let cursor = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
            let start = (line.prefix(cursor).lastIndex(of: " ").map { line.distance(from: line.startIndex, to: $0) + 1 }) ?? 0
            let item = #"{"name":"9","description":"","kind":"file","dangerous":false,"matches":[],"edit":{"start":\#(start),"end":\#(cursor),"text":"9","cursor":\#(start + 1)}}"#
            return #"{"version":1,"pending":false,"items":[\#(item)]}"#
        }
        do { try stub.start() } catch {
            FileHandle.standardError.write(Data("snapshot: could not start the fake tine socket: \(error)\n".utf8))
            exit(1)
        }

        tineStub = stub
        UserDefaults.standard.register(defaults: ["snapshotTineSocket": path, ConversationShellCompleter.enabledKey: true])
    }

    static var heavyConversationTurns: Int { UserDefaults.standard.integer(forKey: "snapshotConversationHeavy") }

    static var conversationTranscript: URL {
        let slug = conversationFolder.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined()
        return Store.claudeDirectory.appending(path: "projects/\(slug)/\(conversationSession).jsonl")
    }

    static func seedConversationFixture() {
        guard UserDefaults.standard.bool(forKey: "snapshotConversation") else { return }
        guard let fixtureHome = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], !fixtureHome.isEmpty else {
            FileHandle.standardError.write(Data("snapshot: -snapshotConversation needs CFFIXED_USER_HOME pointing at an empty fixture home\n".utf8))
            exit(1)
        }

        try? FileManager.default.createDirectory(atPath: conversationFolder, withIntermediateDirectories: true)
        if usesCodexConversation {
            guard UserDefaults.standard.bool(forKey: "codexEnabled"),
                  Store.codexDirectory.resolvingSymlinksInPath().path == URL(filePath: fixtureHome).appending(path: ".codex").resolvingSymlinksInPath().path
            else {
                FileHandle.standardError.write(Data("snapshot: Codex conversation fixtures require -codexEnabled YES and the fixture home’s CODEX_HOME\n".utf8))
                exit(1)
            }

            seedCodexConversationFixture()
            return
        }
        if usesAntigravityConversation {
            let directory = AntigravityIndex.home(user: URL(filePath: fixtureHome))
            guard UserDefaults.standard.bool(forKey: "antigravityEnabled"),
                  Store.antigravityDirectory.resolvingSymlinksInPath().path == directory.resolvingSymlinksInPath().path
            else {
                FileHandle.standardError.write(Data("snapshot: Antigravity conversation fixtures require -antigravityEnabled YES and the fixture home’s .gemini/antigravity-cli\n".utf8))
                exit(1)
            }

            seedAntigravityConversationFixture(in: directory)
            return
        }
        if !settlesQueuedScript, showsQueuedScript || UserDefaults.standard.bool(forKey: "snapshotConversationScript") { spawnForegroundCommand() }
        if UserDefaults.standard.bool(forKey: "snapshotConversationProcessShell") { spawnProcessShell(in: URL(filePath: fixtureHome).appending(path: "claude-tmp")) }
        let transcript = conversationTranscript
        let directory = transcript.deletingLastPathComponent()
        if showsSlashCommands {
            let commands = URL(filePath: fixtureHome).appending(path: ".claude/commands")
            try? FileManager.default.createDirectory(at: commands, withIntermediateDirectories: true)
            try? "---\ndescription: Compare two ledger exports\n---\nCompare the totals in both reports.".write(to: commands.appending(path: "compare-exports.md"), atomically: true, encoding: .utf8)
        }
        if advisorFixture != nil {
            let claude = URL(filePath: fixtureHome).appending(path: ".claude")
            try? FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
            try? #"{"advisorModel":"claude-fable-5-2"}"#.write(to: claude.appending(path: "settings.json"), atomically: true, encoding: .utf8)
        }
        if showsShellCompletions { startTineStub() }
        if heavyConversationTurns > 0 {
            guard Store.claudeDirectory.resolvingSymlinksInPath().path == URL(filePath: fixtureHome).appending(path: ".claude").resolvingSymlinksInPath().path else {
                conversationPerfFailure("heavy fixture requires the fixture home's .claude directory")
            }

            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                if let source = UserDefaults.standard.string(forKey: "snapshotConversationTranscript") {
                    try? FileManager.default.removeItem(at: transcript)
                    try FileManager.default.copyItem(at: URL(filePath: source), to: transcript)
                    print("perf conversation fixture: cloned \(source)")
                    return
                }
                let data = try showsStressConversation ? stressConversationFixture(turns: heavyConversationTurns) : heavyConversationFixture(turns: heavyConversationTurns)
                try data.write(to: transcript, options: .atomic)
                print("perf conversation fixture: generated \(heavyConversationTurns) \(showsStressConversation ? "stress " : "")turns, \(data.count) bytes")
            } catch {
                conversationPerfFailure("could not seed fixture: \(error)")
            }
            return
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let effort = UserDefaults.standard.string(forKey: "snapshotConversationEffort").map { [#"{"type":"api-request","querySource":"repl_main_thread","params":{"model":"claude-sonnet-4-5","output_config":{"effort":"\#($0)"}}}"#] } ?? []
        let mode = UserDefaults.standard.string(forKey: "snapshotConversationMode") ?? "auto"
        let records = showsEmptyConversation ? [] : conversationRecords()
        var lines = effort + [#"{"type":"permission-mode","permissionMode":"\#(mode)","sessionId":"\#(conversationSession)"}"#] + records.map { String(decoding: (try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data(), as: UTF8.self) }
        if showsWatching, !showsEmptyConversation {
            let timestamp = Date.now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
            lines.append(#"{"type":"user","uuid":"ship-fixture","sessionId":"\#(conversationSession)","cwd":"\#(conversationFolder)","timestamp":"\#(timestamp)","message":{"role":"user","content":"<command-name>/ship</command-name>\n<command-args>https://github.com/acme/billing/pull/4821</command-args>"}}"#)
        }
        if showsWorktrees { lines = seedWorktreeFixture(lines) }
        try? (lines.joined(separator: "\n") + "\n").write(to: transcript, atomically: true, encoding: .utf8)
        guard !showsEmptyConversation else { return }

        let subagents = directory.appending(path: "\(conversationSession)/subagents")
        try? FileManager.default.createDirectory(at: subagents, withIntermediateDirectories: true)
        let subagentLines = [
            #"{"type":"user","uuid":"docs-prompt","isSidechain":true,"timestamp":"\#(conversationStart.addingTimeInterval(280).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))","message":{"role":"user","content":"Review docs/columns.md for the new plan name column."}}"#,
            #"{"type":"assistant","uuid":"docs-read","isSidechain":true,"timestamp":"\#(conversationStart.addingTimeInterval(283).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))","message":{"content":[{"type":"tool_use","id":"docs-read","name":"Read","input":{"file_path":"/fixture/docs/columns.md"}}]}}"#,
            #"{"type":"user","uuid":"docs-result","isSidechain":true,"timestamp":"\#(conversationStart.addingTimeInterval(285).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))","message":{"content":[{"type":"tool_result","tool_use_id":"docs-read","content":"Export columns\nDate, Amount"}]}}"#,
            #"{"type":"assistant","uuid":"docs-reply","isSidechain":true,"timestamp":"\#(conversationStart.addingTimeInterval(290).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))","message":{"content":[{"type":"text","text":"The column list needs **Plan name** after Amount. I’m also checking the CSV header example."}]}}"#,
        ]
        try? (subagentLines.joined(separator: "\n") + "\n").write(to: subagents.appending(path: "agent-agent-docs.jsonl"), atomically: true, encoding: .utf8)
        try? #"{"agentType":"general-purpose","description":"Review the docs for the export column","toolUseId":"t8"}"#.write(to: subagents.appending(path: "agent-agent-docs.meta.json"), atomically: true, encoding: .utf8)
        guard UserDefaults.standard.bool(forKey: "snapshotConversationScriptAgents") else { return }

        for (index, title) in ["Check the export column", "Check the import column"].enumerated() {
            let reply = #"{"type":"assistant","uuid":"script-agent-\#(index)","isSidechain":true,"timestamp":"\#(Date.now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))","message":{"content":[{"type":"tool_use","id":"inner-\#(index)","name":"Read","input":{"file_path":"/fixture"}}]}}"#
            try? (reply + "\n").write(to: subagents.appending(path: "agent-script-\(index).jsonl"), atomically: true, encoding: .utf8)
            try? #"{"agentType":"general-purpose","description":"\#(title)","toolUseId":"repl_fixture\#(index)"}"#.write(to: subagents.appending(path: "agent-script-\(index).meta.json"), atomically: true, encoding: .utf8)
        }
    }

    private static func spawnForegroundCommand() {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = ["-c", "true && eval 'sleep 120 | cat' < /dev/null && pwd -P >| /private/tmp/berth-fixture-cwd"]
        try? process.run()
        processShell = process
    }

    private static func spawnProcessShell(in root: URL) {
        let tasks = root.appending(path: "-fixture/\(conversationSession)/tasks")
        let script = root.appending(path: "rel246.sh")
        let output = tasks.appending(path: "bproc1.output")
        try? FileManager.default.createDirectory(at: tasks, withIntermediateDirectories: true)
        try? "sleep 120\n".write(to: script, atomically: true, encoding: .utf8)
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let process = Process()
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = ["-c", "bash \(script.path) && pwd -P"]
        process.standardOutput = try? FileHandle(forWritingTo: output)
        try? process.run()
        processShell = process
    }

    private static func seedWorktreeFixture(_ lines: [String]) -> [String] {
        let git = { (arguments: [String], folder: String) in
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/git")
            process.arguments = arguments
            process.currentDirectoryURL = URL(filePath: folder)
            try? process.run()
            process.waitUntilExit()
        }
        let manager = FileManager.default
        let worktrees = conversationFolder + ".worktrees"
        try? manager.removeItem(atPath: worktrees)
        try? manager.removeItem(atPath: conversationFolder + "/.git")
        git(["init", "-q", "-b", "main"], conversationFolder)
        let stops = [("main", conversationFolder, 213), ("fix/a", worktrees + "/fix-a", 312), ("main", conversationFolder, 181), ("feat/b", worktrees + "/feat-b", 178)]
        for (branch, folder, _) in stops where folder != conversationFolder {
            let name = URL(filePath: folder).lastPathComponent
            let admin = conversationFolder + "/.git/worktrees/" + name
            try? manager.createDirectory(atPath: admin, withIntermediateDirectories: true)
            try? manager.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try? "ref: refs/heads/\(branch)\n".write(toFile: admin + "/HEAD", atomically: true, encoding: .utf8)
            try? "../..\n".write(toFile: admin + "/commondir", atomically: true, encoding: .utf8)
            try? folder.appending("/.git\n").write(toFile: admin + "/gitdir", atomically: true, encoding: .utf8)
            try? "gitdir: \(admin)\n".write(toFile: folder + "/.git", atomically: true, encoding: .utf8)
        }
        let total = Double(stops.reduce(0) { $0 + $1.2 })
        let withCwd = lines.indices.filter { lines[$0].contains(#""cwd":"#) }
        let stopOf = { (position: Int) -> (String, String, Int) in
            let share = Double(position) / Double(withCwd.count) * total
            var passed = 0.0
            return stops.first { stop in
                passed += Double(stop.2)
                return share < passed
            } ?? stops[stops.count - 1]
        }
        var relabelled = lines
        for (position, index) in withCwd.enumerated() {
            guard var record = (try? JSONSerialization.jsonObject(with: Data(lines[index].utf8))) as? [String: Any] else { continue }

            let stop = stopOf(position)
            record["cwd"] = stop.1
            record["gitBranch"] = stop.0
            relabelled[index] = String(decoding: (try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data(), as: UTF8.self)
        }
        return relabelled
    }

    static func conversationRecord(id: String, type: String, date: Date, blocks: [[String: Any]]) throws -> Data {
        let message: [String: Any] = ["role": type, "id": "msg-\(id)", "content": blocks, "model": "claude-sonnet-4-5"]
        let record: [String: Any] = [
            "type": type, "uuid": id, "timestamp": date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)),
            "sessionId": conversationSession, "cwd": conversationFolder, "gitBranch": "fixture-ledger", "message": message,
        ]
        var line = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes])
        line.append(10)
        return line
    }

    private static func heavyConversationFixture(turns: Int) throws -> Data {
        let image: [String: Any] = ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": fixtureImage(format: .jpeg).base64EncodedString()]]
        let finished = Date.now.addingTimeInterval(-30)
        var data = Data()
        for turn in 1...turns {
            let id = "heavy-\(turn)"
            let start = finished.addingTimeInterval(-Double(turns - turn + 1) * 45)
            var prompt: [[String: Any]] = [["type": "text", "text": "Check the invented ledger export for batch \(turn) and show the Swift, Python and JSON examples."]]
            if (turns - turn).isMultiple(of: 6), turns - turn < 18 { prompt.append(image) }
            try data.append(conversationRecord(id: "\(id)-prompt", type: "user", date: start, blocks: prompt))
            for index in 0..<(5 + turn % 11) {
                let call = "\(id)-tool-\(index)"
                let (name, input, output) = heavyConversationTool(turn: turn, index: index)
                let date = start.addingTimeInterval(Double(2 * index + 1))
                try data.append(conversationRecord(id: call, type: "assistant", date: date, blocks: [["type": "tool_use", "id": call, "name": name, "input": input]]))
                try data.append(conversationRecord(id: "\(call)-result", type: "user", date: date.addingTimeInterval(1), blocks: [["type": "tool_result", "tool_use_id": call, "content": output]]))
            }
            try data.append(conversationRecord(id: "\(id)-reply", type: "assistant", date: start.addingTimeInterval(35), blocks: [["type": "text", "text": heavyConversationReply(turn: turn)]]))
        }
        return data
    }

    private static func heavyConversationTool(turn: Int, index: Int) -> (String, [String: String], String) {
        let file = "\(conversationFolder)/Sources/Batch\(turn)/Ledger\(index).swift"
        switch index % 4 {
        case 0: return ("Read", ["file_path": file], (1...12).map { "\($0)\tlet row\($0) = ledger.rows[\($0 - 1)]" }.joined(separator: "\n"))
        case 1: return ("Edit", ["file_path": file, "old_string": "let rows = ledger.rows", "new_string": "let rows = ledger.rows.sorted(by: byDate)"], "Updated the row order in \(file).")
        case 2: return ("Bash", ["command": "swift test --filter LedgerBatch\(turn)Tests", "description": "Verify the export"], "Building fixtures…\nTest Case 'testBatch\(turn)' passed\nExecuted 12 tests, with 0 failures.")
        default: return ("Grep", ["pattern": "ledger.rows", "path": "Sources/Batch\(turn)"], "\(file):12:let rows = ledger.rows")
        }
    }

    static func heavyConversationReply(turn: Int) -> String {
        let swift = (1...28).map { "    static let row\($0) = \(turn * 10 + $0)" }.joined(separator: "\n")
        let python = (1...24).map { "    rows.append((\($0), amount + \($0)))" }.joined(separator: "\n")
        let json = (1...20).map { "  \"row_\($0)\": \(turn + $0)\($0 == 20 ? "" : ",")" }.joined(separator: "\n")
        return """
        ## Ledger batch \(turn)

        I checked the **daily ledger export** against the sample input. The formatter can use a fixed date boundary and keep each `batch_id` intact through the conversion. An empty ledger still produces the header so downstream readers have a stable schema.

        The parser reads amounts as decimals before sorting the rows by date. Tied dates retain their input order, which makes each run reproducible. The examples use invented row values so they can be checked without a database.

        When you fold the totals by day, keep the original currency code on every row. That lets a reader distinguish a missing value from a zero amount and avoids silently mixing two currencies into the same total.

        ### Verification

        - Preserve the **input row count** and retain the first record's date.
        - Round once, after accumulating the daily sum.
        - Keep the JSON keys stable for export consumers.

        | Check | Input | Result |
        | --- | --- | --- |
        | Ordering | Dates with ties | Stable |
        | Empty export | Zero rows | Header only |
        | Precision | Decimal amounts | Exact |

        ```swift
        struct Batch\(turn) {
        \(swift)
        }
        ```

        ```python
        def export_rows(amount):
            rows = []
        \(python)
            return rows
        ```

        ```json
        {
        \(json)
        }
        ```

        The last fixture confirms the same totals in both implementations. Record the batch number alongside the export so a later check can find the exact input.
        """
    }

    private static func seedCodexConversationFixture() {
        let directory = Store.codexDirectory.appending(path: "sessions/2026/01/02")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let timestamp = Date.now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        let metadata: [(String, String)] = [
            ("session_meta", #"{"id":"\#(codexConversationSession)","cwd":"\#(conversationFolder)","timestamp":"\#(timestamp)","originator":"codex-tui","thread_source":"user"}"#),
            ("turn_context", #"{"cwd":"\#(conversationFolder)","model":"gpt-test","effort":"high"}"#),
        ]
        let payloads: [(String, String)] = [
            ("event_msg", #"{"type":"task_started"}"#),
            ("event_msg", #"{"type":"user_message","message":"Fix the usage export and add a plan name column."}"#),
            ("event_msg", #"{"type":"agent_message","phase":"commentary","message":"I'll check the export tests, then update the formatter and column list."}"#),
            ("response_item", #"{"type":"function_call","call_id":"fixture-exec","name":"exec_command","arguments":"{\"cmd\":\"swift test --filter ExportTests\"}"}"#),
            ("response_item", #"{"type":"function_call_output","call_id":"fixture-exec","output":"Chunk ID: fixture\nWall time: 0.4 seconds\nProcess exited with code 0\nOutput:\nExecuted 2 tests, with 0 failures\nhttps://github.com/example/usage/pull/42"}"#),
            ("event_msg", #"{"type":"patch_apply_end","call_id":"fixture-patch","success":true,"changes":{"Sources/Export.swift":{"type":"update","unified_diff":"@@ -1 +1,2 @@\n let formatter = DateFormatter()\n+formatter.timeZone = TimeZone(identifier: \"Europe/Stockholm\")"},"docs/columns.md":{"type":"add","content":"Columns\nDate, Amount, Plan name\n"}}}"#),
            ("event_msg", #"{"type":"web_search_end","call_id":"fixture-search","query":"DateFormatter timeZone","results":[{"title":"DateFormatter","url":"https://developer.apple.com/documentation/foundation/dateformatter"}]}"#),
            ("response_item", #"{"type":"function_call","call_id":"fixture-plan","name":"update_plan","arguments":"{\"plan\":[{\"step\":\"Fix the export and document the column\",\"status\":\"completed\"}]}"}"#),
            ("response_item", #"{"type":"function_call_output","call_id":"fixture-plan","output":"Plan updated"}"#),
            ("event_msg", #"{"type":"agent_message","phase":"final","message":"Fixed the export time zone and added the plan name column. Both export tests pass.\n\nThe column list is in `docs/columns.md`."}"#),
            ("event_msg", #"{"type":"token_count","info":{"last_token_usage":{"input_tokens":61000},"model_context_window":258400}}"#),
        ]
        let tail: [(String, String)]
        if showsEmptyConversation {
            tail = []
        } else if showsCodexApproval {
            tail = [
                ("event_msg", #"{"type":"item_completed","item":{"type":"AgentMessage","id":"fixture-note","content":[{"type":"text","text":"I’ll run the export verification script next."}]}}"#),
                ("response_item", #"{"type":"custom_tool_call","call_id":"fixture-approval","name":"exec","input":"await tools.exec_command({cmd:\"./scripts/check-export.sh\", sandbox_permissions:\"require_escalated\", justification:\"Run the export verification script against the generated fixture.\"})"}"#),
            ]
        } else if showsCodexTasks {
            tail = [
                ("response_item", #"{"type":"function_call","name":"spawn_agent","call_id":"fixture-agent","arguments":"{\"task_name\":\"docs\",\"message\":\"Check the export documentation\"}"}"#),
                ("event_msg", #"{"type":"item_completed","item":{"type":"SubAgentActivity","kind":"started","id":"fixture-agent","agent_thread_id":"\#(codexConversationChild)","agent_path":"/root/docs"}}"#),
                ("response_item", #"{"type":"function_call_output","call_id":"fixture-agent","output":"Started docs agent"}"#),
                ("event_msg", #"{"type":"task_complete"}"#),
            ]
            let child = [
                #"{"timestamp":"\#(timestamp)","type":"session_meta","payload":{"id":"\#(codexConversationChild)","thread_source":"subagent","source":{"subagent":{"thread_spawn":{"parent_thread_id":"\#(codexConversationSession)","agent_path":"/root/docs","agent_role":"Reviewer"}}}}}"#,
                #"{"timestamp":"\#(timestamp)","type":"event_msg","payload":{"type":"task_started"}}"#,
                #"{"timestamp":"\#(timestamp)","type":"event_msg","payload":{"type":"user_message","message":"Check the export documentation."}}"#,
                #"{"timestamp":"\#(timestamp)","type":"event_msg","payload":{"type":"agent_message","message":"I’m reviewing the CSV examples."}}"#,
            ]
            try? (child.joined(separator: "\n") + "\n").write(to: directory.appending(path: "rollout-2026-01-02T10-01-00-\(codexConversationChild).jsonl"), atomically: true, encoding: .utf8)
        } else {
            tail = (UserDefaults.standard.string(forKey: "snapshotConversationStatus") ?? "busy") == "busy" ? [] : [("event_msg", #"{"type":"task_complete"}"#)]
        }
        let now = Date.now
        let records = metadata + (showsEmptyConversation ? [] : payloads + tail)
        let lines = records.enumerated().map { index, record in
            let date = now.addingTimeInterval(Double(min(index - metadata.count - payloads.count + 2, 0))).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
            return #"{"timestamp":"\#(date)","type":"\#(record.0)","payload":\#(record.1)}"#
        }
        let url = directory.appending(path: "rollout-2026-01-02T10-00-00-\(codexConversationSession).jsonl")
        try? (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private static func seedAntigravityConversationFixture(in directory: URL) {
        let logs = directory.appending(path: "brain/\(antigravityConversationSession)/.system_generated/logs")
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: directory.appending(path: "conversations"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: directory.appending(path: "conversations/\(antigravityConversationSession).db").path, contents: Data())
        let prompt = "Use UTC for the daily export and document the new default."
        let started = Int(conversationStart.timeIntervalSince1970 * 1000)
        let history = #"{"display":"\#(prompt)","timestamp":\#(started),"workspace":"\#(conversationFolder)","conversationId":"\#(antigravityConversationSession)"}"#
        try? (history + "\n").write(to: directory.appending(path: "history.jsonl"), atomically: true, encoding: .utf8)

        let usage = UserDefaults.standard.bool(forKey: "snapshotConversationNoContext") ? "" : #""model":"gemini-4-neon-high","input_tokens":84000,"cache_read_tokens":16000,"#
        var lines = [
            #"{"step_index":0,"type":"USER_INPUT","content":"<USER_REQUEST>\n\#(prompt)\n</USER_REQUEST>\n<ADDITIONAL_METADATA>Workspace export fixture</ADDITIONAL_METADATA>"}"#,
            #"{"step_index":1,"type":"PLANNER_RESPONSE","content":"I’ll read the exporter and its test together.","tool_calls":[{"name":"read_file","args":{"Path":"Sources/DailyExport.swift"}},{"name":"read_file","args":{"Path":"Tests/DailyExportTests.swift"}}]}"#,
            #"{"step_index":2,"type":"GENERIC","status":"DONE","content":"formatter.timeZone = .current"}"#,
            ##"{"step_index":3,"type":"GENERIC","status":"DONE","content":"#expect(exportDate == \"2026-03-04\")"}"##,
            #"{"step_index":4,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"edit_file","args":{"Path":"Sources/DailyExport.swift","Target":"formatter.timeZone = .current","Replacement":"formatter.timeZone = TimeZone(secondsFromGMT: 0)"}}]}"#,
            #"{"step_index":5,"type":"GENERIC","status":"DONE","content":"Updated Sources/DailyExport.swift"}"#,
            #"{"step_index":6,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"run_command","args":{"CommandLine":"swift test --filter DailyExportTests","toolSummary":"Check the daily export test"}}]}"#,
            #"{"step_index":7,"type":"GENERIC","status":"DONE","content":"Created At: 10:00:00\nCompleted At: 10:00:01\nCommand exited with code 0.\n\nCommand output:\nExecuted 2 tests, with 0 failures."}"#,
            #"{"step_index":8,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"search_web","args":{"query":"Foundation DateFormatter timeZone"}}]}"#,
            #"{"step_index":9,"type":"GENERIC","status":"DONE","content":"DateFormatter uses its timeZone for formatting."}"#,
            ##"{"step_index":10,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"write_file","args":{"Path":"docs/daily-export.md","Content":"# Daily export\n\nDates are formatted in UTC.\n"}}]}"##,
            #"{"step_index":11,"type":"GENERIC","status":"DONE","content":"Created docs/daily-export.md"}"#,
            #"{"step_index":12,"type":"PLANNER_RESPONSE","status":"DONE",\#(usage)"content":"Daily exports now use UTC. Both export tests passed, and the default is documented in docs/daily-export.md."}"#,
        ]
        if showsAntigravityApproval {
            lines += [
                #"{"step_index":13,"type":"USER_INPUT","content":"<USER_REQUEST>Run the sample export too.</USER_REQUEST>"}"#,
                #"{"step_index":14,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"run_command","args":{"CommandLine":"./scripts/daily-export.sh --sample","toolSummary":"Generate a sample daily export to verify the UTC date."}}]}"#,
            ]
        }
        if showsAntigravityTasks {
            lines += [
                #"{"step_index":13,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"update_steps","args":{"steps":[{"title":"Format dates in UTC","status":"done"},{"title":"Document the default","status":"in_progress"}]}},{"name":"edit_file","args":{"Path":"Sources/DailyExport.swift","Edits":[{"Target":"let day = Calendar.current","Replacement":"let day = utcCalendar"},{"Target":"formatter.locale = .current","Replacement":"formatter.locale = Locale(identifier: \"en_US_POSIX\")"}]}},{"name":"run_command","args":{"CommandLine":"swift test --filter DailyExportTests","WaitMsBeforeAsync":5000,"toolSummary":"Run the export tests"}}]}"#,
                #"{"step_index":14,"type":"GENERIC","status":"DONE","content":"Plan updated"}"#,
                #"{"step_index":15,"type":"GENERIC","status":"DONE","content":"Updated Sources/DailyExport.swift"}"#,
                #"{"step_index":16,"type":"GENERIC","status":"RUNNING","created_at":"\#(ISO8601DateFormatter().string(from: .now - 50))","content":"Tool is running as a background task with task id: fixture/task-16\nTask Description: swift test --filter DailyExportTests\nTask logs are available at: file:///tmp/fixture.log"}"#,
            ]
        }
        if showsAntigravityError {
            let timer = "Timer: 2m, Prompt: Check the export run"
            lines += [
                #"{"step_index":13,"type":"USER_INPUT","content":"<USER_REQUEST>Run the full export and check it when it finishes.</USER_REQUEST>"}"#,
                #"{"step_index":14,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"schedule","args":{"DurationSeconds":120,"Prompt":"Check the export run","TimerCondition":"fixture"}}]}"#,
                #"{"step_index":15,"type":"GENERIC","status":"RUNNING","content":"Tool is running as a background task with task id: fixture/task-15\nTask Description: \#(timer)"}"#,
                #"{"step_index":16,"type":"PLANNER_RESPONSE","content":"The export is running. I will check it in two minutes."}"#,
                #"{"step_index":17,"type":"SYSTEM_MESSAGE","content":"The following is a <SYSTEM_MESSAGE> not actually sent by the user.\n\n<SYSTEM_MESSAGE>\n[Message] timestamp=2026-03-04T10:02:00Z sender=fixture/task-15 priority=MESSAGE_PRIORITY_HIGH content=Check the export run\n</SYSTEM_MESSAGE>"}"#,
            ]
            seedAntigravityErrorDatabase(at: directory.appending(path: "conversations/\(antigravityConversationSession).db"), index: 18)
        }
        try? (lines.joined(separator: "\n") + "\n").write(to: logs.appending(path: "transcript_full.jsonl"), atomically: true, encoding: .utf8)
    }

    // agy's step payload is protobuf, with the printed error at field 24.3.1
    private static func seedAntigravityErrorDatabase(at url: URL, index: Int) {
        let message = Data("Individual quota reached. Please upgrade your plan for higher limits. Resets in 7m0s.".utf8)
        let details = Data([0x0A, UInt8(message.count)]) + message
        let error = Data([0x1A, UInt8(details.count)]) + details
        let payload = Data([0x08, 17, 0xC2, 0x01, UInt8(error.count)]) + error
        try? FileManager.default.removeItem(at: url)
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open(url.path, &database) == SQLITE_OK,
              sqlite3_exec(database, "CREATE TABLE steps(idx integer PRIMARY KEY, step_type integer NOT NULL DEFAULT 0, status integer NOT NULL DEFAULT 0, step_payload blob)", nil, nil, nil) == SQLITE_OK
        else { return }

        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, "INSERT INTO steps (idx, step_type, status, step_payload) VALUES (?, 17, 3, ?)", -1, &statement, nil) == SQLITE_OK else { return }

        sqlite3_bind_int64(statement, 1, Int64(index))
        _ = payload.withUnsafeBytes { sqlite3_bind_blob(statement, 2, $0.baseAddress, Int32($0.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        sqlite3_step(statement)
    }

    private static func movedShellRecords(base: (String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard UserDefaults.standard.bool(forKey: "snapshotConversationMovedShell") else { return [] }

        let notice = "Command did not complete within its 120s timeout and was moved to the background (ID: bfx7k2m9q). Output is being written to: /private/tmp/claude-501/-private-tmp-berth-conversation-fixture/\(conversationSession)/tasks/bfx7k2m9q.output. You will be notified when it completes. It is running now: do not start a second copy while it runs."
        return [
            base("user", 5, ["role": "user", "content": "<bash-input>npm run build:slow</bash-input>"]),
            base("user", 1, ["role": "user", "content": "<bash-stdout>\(notice)</bash-stdout><bash-stderr></bash-stderr>"]),
        ]
    }

    private static func scriptRecords(base: (String, TimeInterval, [String: Any]) -> [String: Any], assistant: (TimeInterval, [[String: Any]]) -> [String: Any], use: (String, String, [String: Any]) -> [String: Any], result: (String, String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard UserDefaults.standard.bool(forKey: "snapshotConversationScript") else { return [] }

        let virtual = { (record: [String: Any]) -> [String: Any] in record.merging(["isVirtual": true]) { $1 } }
        let counting = "const counts = await $`wc -l exports/*.csv`.text();\ncounts"
        let slow = "const out = await $`sleep 120 | cat`.text();\nout"
        return [
            assistant(3, [use("tscript1", "REPL", ["code": counting, "description": "Count the rows in each export"])]),
            result("tscript1", "(dispatched #14)", 1, [:]),
            assistant(1, [use("tscript1poll", "Poll", [:])]),
            result("tscript1poll", "<system>authentic event nonces for this delivery: x</system>", 3, [:]),
            virtual(assistant(0, [use("repl_wc", "Bash", ["command": "wc -l exports/*.csv", "description": "Count the rows in each export"])])),
            virtual(result("repl_wc", "", 0, ["toolUseResult": ["stdout": "  412 exports/march.csv\n  398 exports/april.csv", "stderr": "", "interrupted": false]])),
            assistant(2, [use("tscript3", "REPL", ["code": "await $`ffmpeg -i clip.mp4 -f null -`", "description": "Scan the recording"])]),
            result("tscript3", "(dispatched #16)", 1, [:]),
            assistant(1, [use("tscript3poll", "Poll", [:])]),
            result("tscript3poll", "<system>authentic event nonces for this delivery: x</system>", 3, [:]),
            virtual(assistant(0, [use("repl-error-7", "REPL", [:])])),
            virtual(base("user", 0, ["role": "user", "content": [["type": "tool_result", "tool_use_id": "repl-error-7", "content": "ShellError: [still running] The command did not finish within its 90s timeout. It was NOT killed: it continues as background task bk7q2, and its output streams to /private/tmp/claude-501/x/tasks/bk7q2.output. Read that file.", "is_error": true]]])),
            assistant(3, [use("tscript2", "REPL", ["code": slow, "description": "Find the loud part of the recording"])]),
            result("tscript2", "(dispatched #15)", 1, [:]),
        ]
    }

    private static func queuedScriptRecords(base: (String, TimeInterval, [String: Any]) -> [String: Any], assistant: (TimeInterval, [[String: Any]]) -> [String: Any], use: (String, String, [String: Any]) -> [String: Any], result: (String, String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard showsQueuedScript else { return [] }

        let code = "const probe = await $`sleep 120 | cat`.text();\nprobe"
        let call = assistant(3, [use("tscriptq", "REPL", ["code": code, "description": "Probe the audio clip"])])
        let dispatch = result("tscriptq", "(dispatched #17)", 1, [:])
        var prompt = base("attachment", 2, [:])
        prompt.removeValue(forKey: "message")
        prompt["attachment"] = ["type": "queued_command", "commandMode": "prompt", "prompt": "if you need whisper, let me know", "origin": ["kind": "human"]]
        let records = [call, dispatch, prompt]
        guard settlesQueuedScript else { return records }

        var settle = base("attachment", 3, [:])
        settle.removeValue(forKey: "message")
        let timestamp = settle["timestamp"] as? String ?? ""
        let envelope = #"<event nonce="x" kind="repl-eval" at="\#(timestamp)" eval="17" status="settled"><result>Audio: pcm_s16le, 16000 Hz, mono</result></event>"#
        settle["attachment"] = ["type": "poll_events", "envelopes": [envelope], "kinds": ["repl-eval"], "toolsUsed": ["Bash"], "endsRequest": true]
        let toolID = "repl_ffprobe"
        let bash = assistant(0, [use(toolID, "Bash", ["command": "ffprobe -hide_banner clip.wav", "description": "Inspect the audio format"])]).merging(["isVirtual": true]) { $1 }
        let output = "Input #0, wav, from 'clip.wav':\n  Duration: 00:00:12.00, bitrate: 256 kb/s\n  Stream #0:0: Audio: pcm_s16le, 16000 Hz, mono, s16, 256 kb/s"
        return records + [
            settle, bash,
            result(toolID, "", 0, ["isVirtual": true, "toolUseResult": ["stdout": "", "stderr": output, "interrupted": false]]),
            assistant(2, [["type": "text", "text": "The clip is a 16 kHz mono WAV. I’ll let you know if I need Whisper to transcribe it."]]),
        ]
    }

    private static func runningShellRecords(base: (String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard UserDefaults.standard.bool(forKey: "snapshotConversationRunningShell") else { return [] }

        let started = Date.now.addingTimeInterval(-68).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        return [base("user", 1, ["role": "user", "content": "<bash-input>npm run build:slow</bash-input>"]).merging(["timestamp": started]) { $1 }]
    }

    private static func overlappingShellRecords(base: (String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard UserDefaults.standard.bool(forKey: "snapshotConversationOverlappingShells") else { return [] }

        let started = Date.now.addingTimeInterval(-3).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        return [base("user", 1, ["role": "user", "content": "<bash-input>brew uninstall --cask --zap docker-desktop</bash-input>"]).merging(["timestamp": started]) { $1 }]
    }

    private static func monitorRecords(assistant: (TimeInterval, [[String: Any]]) -> [String: Any], use: (String, String, [String: Any]) -> [String: Any], result: (String, String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard UserDefaults.standard.bool(forKey: "snapshotConversationMonitor") else { return [] }

        return [
            assistant(2, [use("tmon", "Monitor", ["description": "Watch the export CI run", "command": "gh run watch 4821", "timeout_ms": 3_600_000, "persistent": false])]),
            result("tmon", "Monitor started (task bmon7q2, expires in 60m).", 1, ["toolUseResult": ["taskId": "bmon7q2", "timeoutMs": 3_600_000, "persistent": false]]),
        ]
    }

    private static func stoppedAgentRecords(base: (String, TimeInterval, [String: Any]) -> [String: Any], assistant: (TimeInterval, [[String: Any]]) -> [String: Any], use: (String, String, [String: Any]) -> [String: Any], result: (String, String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard UserDefaults.standard.bool(forKey: "snapshotConversationStoppedAgent") else { return [] }

        let title = "Audit the CSV export"
        let stopped = "Successfully stopped task: agent-csv (\(title))"
        return [
            assistant(2, [use("tstop1", "Agent", ["description": title, "subagent_type": "general-purpose", "prompt": "Check the CSV headers.", "run_in_background": true])]),
            result("tstop1", "Async agent launched successfully.\nagentId: agent-csv (internal ID, do not mention to user)", 1, ["toolUseResult": ["isAsync": true, "status": "async_launched", "agentId": "agent-csv"]]),
            assistant(2, [use("tstop2", "TaskStop", ["task_id": "agent-csv"])]),
            result("tstop2", stopped, 1, ["toolUseResult": ["message": stopped, "task_id": "agent-csv", "task_type": "local_agent", "command": title]]),
            base("user", 1, ["role": "user", "content": "<task-notification><task-id>agent-csv</task-id><status>killed</status><summary>Agent \"\(title)\" was stopped by Claude</summary></task-notification>"])
                .merging(["origin": ["kind": "task-notification"]]) { $1 },
            assistant(1, [["type": "text", "text": "I stopped the CSV audit after confirming the headers."]]),
        ]
    }

    private static func waitingRecords(assistant: (TimeInterval, [[String: Any]]) -> [String: Any], use: (String, String, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard UserDefaults.standard.bool(forKey: "snapshotConversationWaiting") else { return [] }

        return [
            assistant(2, [["type": "text", "text": "I'll report when the checks are done."]]),
            assistant(1, [use("twait", "Poll", [:])]),
        ]
    }

    private static func advisorRecords(base: (String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard let advisorFixture else { return [] }

        var records = [
            base("user", 5, ["role": "user", "content": "Is the export batching safe to ship?"]),
            base("assistant", 2, ["role": "assistant", "id": "msg-advisor", "model": "claude-sonnet-4-5", "content": [["type": "server_tool_use", "id": "srvtoolu_fixture", "name": "advisor", "input": [:]]]]),
        ]
        if advisorFixture == "done" {
            records.append(base("assistant", 14, ["role": "assistant", "id": "msg-advisor", "model": "claude-sonnet-4-5", "content": [["type": "advisor_tool_result", "tool_use_id": "srvtoolu_fixture", "content": ["type": "advisor_redacted_result", "encrypted_content": "Zml4dHVyZQ=="]]]]))
            records.append(base("assistant", 3, ["role": "assistant", "id": "msg-advisor-reply", "model": "claude-sonnet-4-5", "content": [["type": "text", "text": "The batching is safe to ship."]]]))
        }
        return records
    }

    private static func delegateResultRecords(base: (String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard UserDefaults.standard.bool(forKey: "snapshotConversationDelegateResult") else { return [] }

        let finished = ControlDelegate(delegateId: "a1b2c3d4", status: .idle, harness: "codex", title: "Check the export timeout", summary: "The timeout comes from the 30 s gateway limit, not the query. Streaming rows fixes it, and the regression test passes.")
        let failed = ControlDelegate(delegateId: "e5f6a7b8", status: .failed, harness: "antigravity", title: "Reproduce in the browser")
        let wake = [finished, failed].map(DelegatePolicy.wakeMessage(for:)).joined(separator: "\n\n")
        return [base("user", 4, ["role": "user", "content": wake]), base("assistant", 3, ["role": "assistant", "content": [["type": "text", "text": "Codex found the cause and the browser check failed to start, so I will rerun that one."]]])]
    }

    private static func delegateRecords(base: (String, TimeInterval, [String: Any]) -> [String: Any], assistant: (TimeInterval, [[String: Any]]) -> [String: Any], use: (String, String, [String: Any]) -> [String: Any], result: (String, String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard showsDelegates else { return [] }

        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let started = delegateTabs.enumerated().map { index, child in
            ControlDelegate(delegateId: ControlService.shortID(child.id), status: .starting, harness: child.agent.rawValue, title: delegateTitles[index], note: "Running in the background.")
        }
        let json = { (index: Int) in String(decoding: (try? encoder.encode(started[index])) ?? Data(), as: UTF8.self) }
        let input = { (index: Int, model: String, prompt: String) -> [String: Any] in ["harness": started[index].harness, "model": model, "title": delegateTitles[index], "prompt": prompt] }
        let virtualResult = ((try? JSONSerialization.jsonObject(with: Data(json(1).utf8))) as? [String: Any]) ?? [:]
        let finished = ControlDelegate(delegateId: started[2].delegateId, status: .idle, harness: "claude", title: delegateTitles[2], summary: "Two column descriptions still miss the plan name, and the CSV header table lists the columns in the old order. Both are fixed in docs/columns.md.")
        return [
            base("user", 6, ["role": "user", "content": "Split the export checks. Codex recounts the totals, Antigravity checks the export in the browser and Claude reviews the column docs."]),
            assistant(3, [["type": "text", "text": "I'll hand each check to its own delegate and keep going here."]]),
            assistant(2, [use("d1", "mcp__berth__delegate_task", input(0, "gpt-6-luna", "Recount the invoice totals in exports/march.csv against the ledger."))]),
            result("d1", json(0), 1, [:]),
            assistant(1, [use("d2", "REPL", ["code": "await mcp__berth__delegate_task({ harness: 'antigravity' })", "description": "Delegate the browser check"])]),
            result("d2", "Delegated the browser check", 1, [:]),
            assistant(0, [use("repl_delegate", "mcp__berth__delegate_task", input(1, "gemini-4-neon-high", "Open the staging export page and check that the CSV downloads."))]).merging(["isVirtual": true]) { $1 },
            result("repl_delegate", "", 0, ["toolUseResult": virtualResult, "isVirtual": true]),
            assistant(1, [use("d3", "mcp__berth__delegate_task", input(2, "claude-sonnet-4-5", "Read docs/columns.md and list what the plan name column changes."))]),
            result("d3", json(2), 1, [:]),
            assistant(2, [["type": "text", "text": "All three are running. I will pick up their results as they land."]]),
            base("user", 40, ["role": "user", "content": DelegatePolicy.wakeMessage(for: finished)]),
            assistant(3, [["type": "text", "text": "The docs review is back and the column docs are fixed. Codex and Antigravity are still on theirs."]]),
        ]
    }

    static func seedDelegates(store: Store, claudeSession: String? = nil) {
        guard showsDelegates, let parent = store.selectedTabID else { return }

        for child in delegateTabs {
            store.openShell(cwd: conversationFolder, command: "/bin/sh -c 'exec /bin/sleep 600'", id: child.id)
        }
        let agents = Dictionary(uniqueKeysWithValues: delegateTabs.map { ($0.id, $0.agent) })
        store.tabs.replaceAll(store.tabs.map { tab in agents[tab.id].map { Tab(id: tab.id, kind: .claude, cwd: tab.cwd, sessionID: $0 == .claude ? claudeSession : nil, agent: $0, terminal: tab.terminal) } ?? tab })
        store.activate(.tab(parent))
        let state = { (index: Int, model: String, age: TimeInterval, status: DelegateStatus) in
            DelegateState(delegateID: ControlService.shortID(delegateTabs[index].id), parentTab: parent, agent: delegateTabs[index].agent, model: model, title: delegateTitles[index], startedAt: .now - age, status: status)
        }
        var codex = state(0, "gpt-6-luna", 187, .working)
        codex.latestReply = "March has 412 rows and the ledger 414. The two missing invoices have no currency code, so the export skips them. Checking whether that is on purpose before I change anything."
        if showsDelegateTrust {
            let unstarted = DelegatePolicy.unstarted(harnessName: Agent.codex.harness.name, folder: conversationFolder, age: 187, blockedOnTrust: true)
            codex.status = unstarted.status
            codex.pendingQuestion = unstarted.pendingQuestion
            codex.latestReply = nil
        }
        var antigravity = state(1, "gemini-4-neon-high", 95, .waiting)
        antigravity.pendingQuestion = "Antigravity wants to open https://staging.example.com/exports in the browser. Allow it in the delegate's tab?"
        var claude = state(2, "claude-sonnet-4-5", 300, .idle)
        claude.settledAt = .now - 60
        store.delegateStates = [delegateTabs[0].id: codex, delegateTabs[1].id: antigravity, delegateTabs[2].id: claude]
        for (id, state) in store.delegateStates {
            store.control.delegates[id] = DelegateRecord(parent: parent, agent: state.agent, title: state.title, model: state.model, lastStatus: state.status)
        }
    }

    private static func showDelegate(tab: Tab, store: Store) async {
        guard let view = delegateView else { return }

        let child: Tab.ID
        if view == "parent" {
            child = delegateTabs[2].id
        } else {
            child = tab.id
            let id = UUID()
            store.openShell(cwd: conversationFolder, command: "/bin/sh -c 'printf \"\\033]0;Review the March export\\007\"; exec /bin/sleep 600'", id: id)
            guard let terminal = store.tabs.first(where: { $0.id == id })?.terminal, let session = tab.sessionID else { fail("missing delegate fixture tab") }

            let parent = Tab(id: id, kind: .claude, cwd: conversationFolder, sessionID: "delegate-parent", terminal: terminal)
            store.tabs.replaceAll(store.tabs.map { $0.id == id ? parent : $0 })
            let status = DelegateStatus(sessionState: store.liveBySession[session]?.controlState ?? "idle")
            store.delegateStates[child] = DelegateState(delegateID: ControlService.shortID(child), parentTab: id, agent: tab.agent, model: nil, title: delegateTitles[0], startedAt: .now - 60, status: status)
            store.linkChildTab(child, to: parent)
            store.control.delegates[child] = DelegateRecord(parent: id, agent: tab.agent, title: delegateTitles[0], model: nil, lastStatus: status)
            if view == "side" {
                guard store.showAgentTab(session) else { fail("delegate side tab needs -reviewEnabled YES") }
            } else {
                store.activate(.tab(child))
            }
        }
        if view == "takeover" || view == "parent" {
            if let session = tab.sessionID, view == "takeover" { store.archiveKeepingTab(session) }
            store.control.takeOver(child)
        }
        try? await Task.sleep(for: .seconds(2))
    }

    private static func probeDelegates(store: Store, tab: Tab) {
        guard showsDelegates else { return }

        let children = delegateTabs.map(\.id)
        let layout = store.sidebarLayout(filter: "", status: .all)
        let topLevel = layout.terminalIDs + ((layout.active.map { [$0] } ?? []) + layout.groups).flatMap(\.tabIDs)
        let grouping = "\(store.groupingMode.rawValue) grouping"
        print("delegate child top-level \(store.delegateStates.count == 3 && !topLevel.contains(where: children.contains) ? "PASS" : "FAIL") (\(topLevel.count) top-level tab rows, \(grouping))")
        let waiting = children.filter { store.delegateStates[$0]?.status == .waiting }
        let listed = store.sidebarOrderedTabs.map(\.id)
        let isHidden = !listed.contains(where: children.contains) && !layout.attentionTabIDs.contains(where: children.contains)
        print("delegate child hidden \(isHidden ? "PASS" : "FAIL") (none of \(children.count) children in \(listed.count) ordered tabs or Needs Attention, \(grouping))")
        let codexWaits = !showsDelegateTrust || waiting.contains(delegateTabs[0].id) && store.delegateStates[delegateTabs[0].id]?.pendingQuestion != nil
        let owner = tab.sessionID.map(SidebarItem.session) ?? .tab(tab.id)
        let inAttention = !waiting.isEmpty && codexWaits && layout.waitingDelegateCounts[owner] == waiting.count
            && tab.sessionID.map(layout.attentionIDs.contains) == true && layout.attentionTabIDs.isEmpty
        print("delegate parent needs attention \(inAttention ? "PASS" : "FAIL") (\(waiting.count) waiting children, \(grouping))")
        let turns = store.conversationModels[tab.id]?.turns ?? []
        let calls = turns.flatMap(\.parts).flatMap { part -> [ToolCall] in
            guard case let .cards(calls) = part else { return [] }

            return calls.filter { $0.kind == .delegate }
        }
        let delegates = ConversationDelegates(turns: turns, tab: tab)
        let inPlace = calls.compactMap(\.delegate).count(where: { delegates.results[$0.delegateId] != nil })
        print("delegate card count \(calls.count == 3 && inPlace == 1 ? "PASS" : "FAIL") (\(calls.count) delegate cards, \(inPlace) settled in place)")
    }

    private static func apiErrorRecords(base: (String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard showsApiError else { return [] }

        var failure = base("assistant", 5, ["role": "assistant", "content": [["type": "text", "text": "API Error: Can't reach the API server, check your internet or DNS (ENOTFOUND)"]]])
        failure["isApiErrorMessage"] = true
        return [base("user", 5, ["role": "user", "content": "Try the export again."]), failure]
    }

    private static func conversationRecords() -> [[String: Any]] {
        let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        var clock = conversationStart
        var count = 0
        let base = { (type: String, advance: TimeInterval, message: [String: Any]) -> [String: Any] in
            clock = clock.addingTimeInterval(advance)
            count += 1
            return ["type": type, "uuid": "fixture-\(count)", "timestamp": clock.formatted(format), "sessionId": conversationSession, "cwd": conversationFolder, "gitBranch": "usage-export", "message": message]
        }
        let prompt = { (text: String, advance: TimeInterval) in base("user", advance, ["role": "user", "content": text]) }
        let usage: [String: Any] = ["input_tokens": 3, "cache_read_input_tokens": 61_000, "cache_creation_input_tokens": 700, "output_tokens": 240]
        let assistant = { (advance: TimeInterval, blocks: [[String: Any]]) in base("assistant", advance, ["role": "assistant", "id": "msg-\(count)", "model": "claude-sonnet-4-5", "content": blocks, "usage": usage]) }
        let text = { (value: String) -> [String: Any] in ["type": "text", "text": value] }
        if showsNotices {
            let system = { (subtype: String, fields: [String: Any]) -> [String: Any] in
                var record = base("system", 1, [:])
                record.removeValue(forKey: "message")
                record["subtype"] = subtype
                return record.merging(fields) { $1 }
            }
            let opener = { (origin: [String: Any], content: String) in
                base("user", 1, ["role": "user", "content": content]).merging(["origin": origin]) { $1 }
            }
            return [
                prompt("Run the ledger export in the background.", 0),
                assistant(2, [text("Started it. I will report when it finishes.")]),
                opener(["kind": "task-notification"], "<task-notification><status>completed</status><summary>Ledger export finished</summary></task-notification>"),
                assistant(2, [text("The export finished and all 412 rows are in place.")]),
                opener(["kind": "peer", "name": "reviewer", "body": "The totals match last month's report."], "Another session says the totals match."),
                assistant(2, [text("Good, I will mark the export as verified.")]),
                system("away_summary", ["content": "Ledger export verified against last month: all 412 rows are present and the totals match the March report to the cent. The nightly job still needs a retry policy for the bucket upload, and the two invoices with a missing currency code were left out on purpose. Next step is to add the retry policy, rerun the export for April and compare the row counts again. (turn off recaps in /config)"]),
                system("informational", ["level": "warning", "content": "Context is 90% full"]),
                system("scheduled_task_fire", ["prompt": "check the nightly export", "cron": "0 2 * * *"]),
                system("agents_killed", [:]),
            ]
        }
        if showsSlashRows {
            let slash = { (name: String, args: String) in
                prompt("<command-name>/\(name)</command-name>\n<command-message>\(name)</command-message>\n<command-args>\(args)</command-args>", 1)
                    .merging(["rowSource": "local"]) { $1 }
            }
            let setup = prompt("Set up the ledger export workspace.", 0)
            let reload = slash("reload-skills", "")
            var output = base("system", 1, [:])
            output.removeValue(forKey: "message")
            output["subtype"] = "local_command"
            output["content"] = "<local-command-stdout>Reloaded skills: 12 skills available (1 added, 0 removed).</local-command-stdout>"
            output["commandRun"] = ["command": "reload-skills", "args": ""]
            let call = { (id: String, name: String, input: [String: Any]) in assistant(2, [["type": "tool_use", "id": id, "name": name, "input": input]]) }
            let outcome = { (id: String, output: String, isError: Bool) in
                base("user", 1, ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": output, "is_error": isError]]])
            }
            let bareSkill = prompt("<command-message>ledger:close-month</command-message>\n<command-name>/ledger:close-month</command-name>", 1)
            return [
                setup, reload, output, slash("update-config", "enable export previews"),
                call("s1", "Bash", ["command": "ls exports"]), outcome("s1", "march.csv", false),
                call("s2", "Skill", ["skill": "ledger:close-month"]),
                outcome("s2", "Skill ledger:close-month cannot be used with Skill tool due to disable-model-invocation. Ask the user to run /ledger:close-month themselves.", true),
                call("s3", "Bash", ["command": "ls exports/archive"]), outcome("s3", "2025.csv", false),
                bareSkill,
                assistant(2, [text("Export previews are now enabled for this workspace.")]),
            ]
        }
        if showsTools {
            let use = { (id: String, name: String, input: [String: Any]) -> [String: Any] in ["type": "tool_use", "id": id, "name": name, "input": input] }
            let outcome = { (id: String, output: String, extra: [String: Any]) -> [String: Any] in
                base("user", 1, ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": output]]]).merging(extra) { $1 }
            }
            let file = "\(conversationFolder)/Sources/Export.swift"
            let patch: [[String: Any]] = [["oldStart": 41, "oldLines": 4, "newStart": 41, "newLines": 4, "lines": ["     let rows = try fetchRows(for: account)", "-    return rows.map(Row.init)", "+    return try rows.map(Row.init)", " }"]]]
            let longOutput = (1...400).map { "row \($0): \(String(repeating: "x", count: 24))" }.joined(separator: "\n")
            let longFile = (1...300).map { "let value\($0) = \($0) // generated" }.joined(separator: "\n")
            let diagnostics = base("attachment", 1, [:]).merging(["attachment": ["type": "diagnostics", "isNew": true, "files": [["uri": "file://\(file)", "diagnostics": [["message": "Call can throw", "severity": "Error"], ["message": "Unused variable", "severity": "Warning"]]]]]]) { $1 }
            return [
                prompt("Tighten the export code and show me the log.", 0),
                assistant(2, [use("f1", "Edit", ["file_path": file, "old_string": "return rows.map(Row.init)", "new_string": "return try rows.map(Row.init)"])]),
                outcome("f1", "The file has been updated.", ["toolUseResult": ["structuredPatch": patch]]),
                diagnostics,
                assistant(2, [use("f2", "Bash", ["command": "cat build.log"])]),
                outcome("f2", longOutput, [:]),
                assistant(2, [use("f3", "Write", ["file_path": "\(conversationFolder)/Generated.swift", "content": longFile])]),
                outcome("f3", "File created", [:]),
                assistant(2, [use("f4", "ToolSearch", ["query": "select:Export"]), use("f5", "EnterWorktree", ["name": "export-fix"]), use("f6", "mcp__github__list_issues", [:]), use("f7", "CronCreate", ["cron": "*/10 * * * *", "prompt": "check the export"])]),
                assistant(2, [text("The export now throws instead of crashing, the log is above and the generated file is written.")]),
                ["type": "cost-state", "sessionId": conversationSession, "totalCostUSD": 3.42, "totalLinesAdded": 412, "totalLinesRemoved": 38, "hasUnknownModelCost": false],
            ]
        }
        if showsQuotes {
            let draft = "> Hi Sam,\n>\n> The nightly export now finishes before the Stockholm office opens, so Monday's numbers are ready when you are.\n>\n> Does Tuesday at ten work for a walkthrough?\n>\n> Best,\n> Alex"
            return [
                prompt("Draft a short reply to Sam about the export.", 0),
                assistant(2, [text("Here is a draft you can send:\n\n\(draft)\n\nIt keeps the ask to a single question.\n\nTwo variants without a blank line before the quote:\nQuoted right after text\n> Short note\n> second line\n\n- A bullet\n  > A quote under the bullet\n- Another bullet")]),
            ]
        }
        if showsLongCode {
            let input = (1...60).map { "export TZ_REGION_\($0)=Europe/Stockholm" }.joined(separator: "\n")
            let output = (1...40).map { "assert(exportedRows[\($0 - 1)].region == expectedRegion)" }.joined(separator: "\n")
            let image: [String: Any] = ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": fixtureImage().base64EncodedString()]]
            let split = base("user", 4, ["role": "user", "content": [text("Please get these in "), text("[Image #3]"), text(" the tables, and compare with "), text("[Image #4]"), image, image]])
            return [
                prompt("How can I verify the time zone for these ledger exports?\n\n```sh\n\(input)\n```", 0),
                assistant(2, [text("This Swift check verifies the region for each exported row.\n\n```swift\n\(output)\n```")]),
                split,
            ]
        }
        if showsWideTable {
            let table = """
            | Buyer or yardstick | Assumption | Company value | Per share |
            |---|---|---|---|
            | Serial acquirer (Visma, Vitec type) | 2-3x sales | 16-22 MSEK | 215-295 SEK |
            | Software buyer, if most revenue is subscriptions that customers keep renewing | 4-5x | 27-33 MSEK | 360-445 SEK |
            | Strategic buyer that wants the AI product and team | 7-10x | 44-61 MSEK | 590-815 SEK |
            | What the 2 MSEK advisor fee hints at | fee is about 3-5% of the price | 40-65 MSEK | 535-865 SEK |
            | Last round | | 68 MSEK | 912.5 SEK |
            """
            return [
                prompt("What might different buyers pay for the company?", 0),
                assistant(2, [text("Here are the estimated values by buyer type and yardstick.\n\n" + table)]),
            ]
        }
        let use = { (id: String, name: String, input: [String: Any]) -> [String: Any] in ["type": "tool_use", "id": id, "name": name, "input": input] }
        let result = { (id: String, output: String, advance: TimeInterval, extra: [String: Any]) -> [String: Any] in
            var record = base("user", advance, ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": output]]])
            record.merge(extra) { $1 }
            return record
        }
        let virtual = { (record: [String: Any]) -> [String: Any] in record.merging(["isVirtual": true]) { $1 } }
        let file = "\(conversationFolder)/Sources/Export.swift"
        let start = clock
        let records = [
            prompt(UserDefaults.standard.string(forKey: "snapshotConversationPrompt") ?? "Why does the usage export fail on CI? It passes locally.", 0),
            assistant(4, [text("I'll start with the export code and the CI log.")]),
            assistant(3, [use("t1", "Grep", ["pattern": "func exportRows", "path": "Sources"])]),
            result("t1", "Sources/Export.swift:12:func exportRows(for account: Account) throws -> [Row] {", 1, [:]),
            assistant(3, [use("t2", "Read", ["file_path": file])]),
            result("t2", (1...42).map { "\($0)\tline \($0) of the export" }.joined(separator: "\n"), 1, [:]),
            assistant(12, [text("The date formatter has no fixed time zone, so the CI runner (UTC) and your Mac (Stockholm) group rows into different days."), use("t3", "Edit", ["file_path": file, "old_string": "let formatter = DateFormatter()\nformatter.dateFormat = \"yyyy-MM-dd\"\nreturn rows.map { formatter.string(from: $0.date) }", "new_string": "let formatter = DateFormatter()\nformatter.dateFormat = \"yyyy-MM-dd\"\nformatter.timeZone = TimeZone(identifier: \"Europe/Stockholm\")\nreturn rows.map { formatter.string(from: $0.date) }"])]),
            result("t3", "The file \(file) has been updated.", 1, [:]),
            assistant(20, [use("t4", "Bash", ["command": "swift test --filter ExportTests", "description": "Run the export tests"])]),
            result("t4", "Building for debugging...\n[1/3] Compiling Export.swift\nTest Suite 'ExportTests' started\nTest Case 'testRowsGroupByDay' passed (0.004 seconds)\nTest Case 'testRowsCrossMidnight' passed (0.002 seconds)\nExecuted 2 tests, with 0 failures in 0.006 seconds", 38, [:]),
            assistant(40, [text("Fixed. The export grouped rows by the machine's time zone, so I pinned it.\n\n## What changed\n\n- `Export.swift` now sets `formatter.timeZone` to **Europe/Stockholm**\n- Both export tests pass\n- Nothing else reads the formatter\n\n```swift\nformatter.timeZone = TimeZone(identifier: \"Europe/Stockholm\")\n```\n\n```ts\nconst blank = (value: string | undefined) => value === undefined || value.trim().length === 0;\nexport function parseRows(fields: string[], values: Map<string, number>) {\n  const total = fields.filter((name) => !blank(name)).length;\n  return values.size === total ? \"ok\" : `mismatch ${total}`;\n}\n```\n\n| Machine | Zone | Result |\n| --- | --- | --- |\n| Mac | Stockholm | passes |\n| CI | UTC | passes now |")]),
            prompt("<bash-input>git log --oneline -8</bash-input>", 2),
            prompt("""
            <bash-stdout>a10b3f2 Pin export time zone
            1df038a Cover midnight boundary
            73c90de Group rows by export day
            b7f4a09 Document CSV columns
            04c2f18 Add export fixtures
            e8a012b Include account name
            659d3a0 Sort export rows
            2fd7408 Add usage export</bash-stdout>
            """, 1),
            prompt("<bash-input>ls missing-dir</bash-input>", 2),
            prompt("<bash-stderr>ls: missing-dir: No such file or directory</bash-stderr>", 1),
            prompt("<bash-input>cd /tmp && for i in 408 409 410 412 325; do gh issue close $i -R gustaferiksson/berth -r completed; done; gh pr close 381 -R gustaferiksson/berth; gh pr close 382 -R gustaferiksson/berth; gh api -X DELETE repos/gustaferiksson/berth/git/refs/heads/browser-read-access</bash-input>", 2),
            prompt("""
            <bash-stdout>Closed issue #408
            Closed issue #409
            Closed issue #410</bash-stdout><bash-stderr></bash-stderr>
            """, 1),
            base("user", 90, ["role": "user", "content": [["type": "text", "text": "Nice. Now add a plan name column, start the slow migration check in the background and have an agent review the docs. [Image #12] [Image #13]"], ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": fixtureImage().base64EncodedString()]], ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": fixtureImage().base64EncodedString()]]]]),
            assistant(5, [text("I'll add the column, then run both checks in parallel.")]),
            assistant(4, [use("t5", "Read", ["file_path": file])]),
            result("t5", (1...60).map { "\($0)\tline \($0)" }.joined(separator: "\n"), 1, [:]),
            assistant(15, [use("t6", "Edit", ["file_path": file, "old_string": "struct Row {\n    let date: Date\n    let amount: Decimal\n}", "new_string": "struct Row {\n    let date: Date\n    let amount: Decimal\n    let planName: String\n}"])]),
            result("t6", "The file \(file) has been updated.", 1, [:]),
            assistant(2, [use("t6b", "Edit", ["file_path": file, "old_string": "let rate = 1", "new_string": "let rate = 2"])]),
            result("t6b", "The file \(file) has been updated.", 1, [:]),
            assistant(6, [text("Column added to `plan_name` and `[Image #12]` is attached. Starting the migration check and the docs review now."), use("t7", "Bash", ["command": "swift test --filter MigrationTests --parallel", "description": "Run the migration check in the background", "run_in_background": true])]),
            result("t7", "Command running in background with ID: bg-migration. Output is being written to: /private/tmp/bg-migration.output", 1, ["toolUseResult": ["backgroundTaskId": "bg-migration"]]),
            assistant(3, [use("t8", "Agent", ["description": "Review the docs for the export column", "subagent_type": "general-purpose", "prompt": "Read docs/columns.md and list what must change for the plan name column.", "run_in_background": !showsForegroundAgent])]),
            result(showsForegroundAgent ? "t8-unused" : "t8", "Async agent launched successfully.\nagentId: agent-docs (internal ID, do not mention to user)", 1, ["toolUseResult": ["isAsync": true, "status": "async_launched", "agentId": "agent-docs", "description": "Review the docs for the export column"]]),
            assistant(4, [use("t10", "REPL", ["code": "await $`ls docs`", "description": "List the docs folder"])]),
            result("t10", "(dispatched #12)", 1, [:]),
            assistant(2, [use("t11", "Poll", [:])]),
            result("t11", "<system>authentic event nonces for this delivery: x</system>", 5, [:]),
            virtual(assistant(0, [use("repl_1", "Bash", ["command": "ls docs", "description": "List the docs folder"])])),
            virtual(result("repl_1", "", 0, ["toolUseResult": ["stdout": "columns.md\nexport.md", "stderr": "", "interrupted": false]])),
            virtual(assistant(0, [use("repl_2", "Read", ["file_path": "\(conversationFolder)/docs/columns.md"])])),
            virtual(result("repl_2", "", 0, ["toolUseResult": ["type": "text", "file": ["filePath": "\(conversationFolder)/docs/columns.md", "content": "# Columns\n\nplan name\n", "numLines": 3]]])),
            assistant(3, [text("The migration check is still running, the docs agent has started. Notes are in [the export docs](https://example.com/docs/export).")]),
            assistant(3, [use("t12", "SendMessage", ["to": "agent-docs", "message": "Also check the CSV header."])]),
            result("t12", "", 1, [:]),
            assistant(30, [use("t9", "Read", ["file_path": "\(conversationFolder)/docs/columns.md"])]),
        ] + pendingRecords(assistant: assistant, use: use, result: result) + queuedRecords(base: base) + imageOnlyRecords(base: base) + pastedImageRecords(base: base) + gappedImageRecords(base: base) + narrowImageRecords(base: base) + mentionRecords(base: base) + apiErrorRecords(base: base) + delegateResultRecords(base: base) + delegateRecords(base: base, assistant: assistant, use: use, result: result) + advisorRecords(base: base) + movedShellRecords(base: base) + runningShellRecords(base: base) + scriptRecords(base: base, assistant: assistant, use: use, result: result) + queuedScriptRecords(base: base, assistant: assistant, use: use, result: result) + overlappingShellRecords(base: base) + monitorRecords(assistant: assistant, use: use, result: result) + stoppedAgentRecords(base: base, assistant: assistant, use: use, result: result) + waitingRecords(assistant: assistant, use: use) + toolImageRecords(base: base, assistant: assistant, use: use)
        let repetitions = UserDefaults.standard.integer(forKey: "snapshotConversationRepeat")
        guard repetitions > 1 else { return records }

        let duration = clock.timeIntervalSince(start) + 1
        return (0..<repetitions).flatMap { repetition in
            records.map { original in
                var record = original
                if let uuid = original["uuid"] as? String { record["uuid"] = "\(uuid)-r\(repetition)" }
                if let timestamp = original["timestamp"] as? String, let date = try? format.parse(timestamp) {
                    record["timestamp"] = date.addingTimeInterval(Double(repetition) * duration).formatted(format)
                }
                if var message = original["message"] as? [String: Any] {
                    if let id = message["id"] as? String { message["id"] = "\(id)-r\(repetition)" }
                    if let blocks = message["content"] as? [[String: Any]] {
                        message["content"] = blocks.filter { repetition == 0 || $0["type"] as? String != "image" }.map { original in
                            var block = original
                            if original["type"] as? String == "tool_use", let id = original["id"] as? String { block["id"] = "\(id)-r\(repetition)" }
                            if original["type"] as? String == "tool_result", let id = original["tool_use_id"] as? String { block["tool_use_id"] = "\(id)-r\(repetition)" }
                            return block
                        }
                    }
                    record["message"] = message
                }
                return record
            }
        }
    }

    private static func fixtureImage(format: NSBitmapImageRep.FileType = .png, size: NSSize = NSSize(width: 240, height: 160)) -> Data {
        let image = NSImage(size: size, flipped: false) { rect in
            NSGradient(colors: [.systemTeal, .systemIndigo])?.draw(in: rect, angle: 35)
            return true
        }
        return image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: format, properties: [:]) } ?? Data()
    }

    private static func toolImageRecords(base: (String, TimeInterval, [String: Any]) -> [String: Any], assistant: (TimeInterval, [[String: Any]]) -> [String: Any], use: (String, String, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard UserDefaults.standard.bool(forKey: "snapshotConversationToolImages") else { return [] }

        let sizes = [NSSize(width: 480, height: 270), NSSize(width: 180, height: 390), NSSize(width: 320, height: 240), NSSize(width: 480, height: 270), NSSize(width: 480, height: 270), NSSize(width: 480, height: 270)]
        let images: [[String: Any]] = sizes.map { ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": fixtureImage(size: $0).base64EncodedString()]] }
        let rendered: [[String: Any]] = [["type": "tool_result", "tool_use_id": "timages", "content": [["type": "text", "text": "Rendered 6 screens"]] + images]]
        return [
            base("user", 1, ["role": "user", "content": "Show me the export screens."]),
            assistant(2, [use("timages", "REPL", ["code": "await Read({file_path: 'export.png'})", "description": "Look at the export screens"])]),
            base("user", 1, ["role": "user", "content": rendered]),
            assistant(2, [["type": "text", "text": "The export screens now show the plan name."]]),
        ]
    }

    private static func imageOnlyRecords(base: (String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard UserDefaults.standard.bool(forKey: "snapshotConversationImageOnly") else { return [] }

        return [base("user", 1, ["role": "user", "content": [["type": "text", "text": "[Image #1]"], ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": fixtureImage().base64EncodedString()]]]])]
    }

    private static func pastedImageRecords(base: (String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard UserDefaults.standard.bool(forKey: "snapshotConversationPastedImages") else { return [] }

        let text = "[Image #247] unselected\n\n[Image #248]\n\n<pasted_content id=\"4cbd\">\n selected\n\nwhy is the second row not right\n\nalso is this how the composer should look like? \n</pasted_content id=\"4cbd\">\n\n[Image #250] I thought it was supposed to be like this? [Image #251]"
        let image: [String: Any] = ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": fixtureImage().base64EncodedString()]]
        return [base("user", 1, ["role": "user", "content": [["type": "text", "text": text], image, image, image, image]]).merging(["imagePasteIds": [247, 248, 250, 251]]) { $1 }]
    }

    private static func gappedImageRecords(base: (String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard let mode = UserDefaults.standard.string(forKey: "snapshotConversationGappedImages") else { return [] }

        let text = "[Image #19] this has some issues, the legend overlaps the chart and the axis labels are cut off when there are many metrics selected.\n\nthe menubar has a stray divider and the icon is not aligned with the other items in the app\n\n[Image #21] switching to scatter moves the UI slightly\n\n[Image #23] when there aren't any metrics to choose from this shouldn't happen"
        let image: [String: Any] = ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": fixtureImage().base64EncodedString()]]
        let pasted = "[Image #19]\n\n<pasted_content id=\"6a3f\">\n this has some issues, the legend overlaps the chart\n\nthe menubar has a stray divider in the app \n\n</pasted_content id=\"6a3f\">\n\n[Image #21]\n\n<pasted_content id=\"6a3f\">\n switching to scatter moves the UI slightly\n\n\n \n</pasted_content id=\"6a3f\">\n\n[Image #23] when there aren't any metrics to choose from this shouldn't happen"
        if mode == "pasted" { return [base("user", 1, ["role": "user", "content": [["type": "text", "text": pasted], image, image, image]]).merging(["imagePasteIds": [19, 21, 23]]) { $1 }] }

        let segments = text.components(separatedBy: "\n\n[Image #").enumerated().map { $0.offset == 0 ? $0.element : "[Image #" + $0.element }
        let blocks: [[String: Any]] = mode == "single" ? [["type": "text", "text": text], image, image, image] : segments.flatMap { [["type": "text", "text": $0 + "\n\n"], image] }
        return [base("user", 1, ["role": "user", "content": blocks]).merging(["imagePasteIds": [19, 21, 23]]) { $1 }]
    }

    private static func narrowImageRecords(base: (String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard UserDefaults.standard.bool(forKey: "snapshotConversationNarrowImages") else { return [] }

        let sizes = [NSSize(width: 40, height: 130), NSSize(width: 78, height: 256), NSSize(width: 78, height: 256)]
        let images: [[String: Any]] = sizes.map { ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": fixtureImage(size: $0).base64EncodedString()]] }
        let content: [[String: Any]] = [["type": "text", "text": "[Image #7] [Image #42] [Image #291]"]] + images
        return [base("user", 1, ["role": "user", "content": content]).merging(["imagePasteIds": [7, 42, 291]]) { $1 }]
    }

    private static func mentionRecords(base: (String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard let folder = UserDefaults.standard.string(forKey: "snapshotConversationMentions") else { return [] }

        let text = "@\(folder)/Screen Recording demo.mov break down this video, then compare @\(folder)/diagram.png with @\(folder)/notes.txt and @\(folder)/gone.pdf. The pricelists are placed here @\(folder)/Acme\\ STC, this is the email, and @\(folder)/Acme\\ STC/pricelists has the rest."
        return [base("user", 1, ["role": "user", "content": text])]
    }

    private static func queuedRecords(base: (String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        guard let text = UserDefaults.standard.string(forKey: "snapshotConversationQueued") ?? UserDefaults.standard.string(forKey: "snapshotConversationQueuedShellRemount") else { return [] }

        return [base("queue-operation", 1, [:]).merging(["operation": "enqueue", "content": text]) { $1 }]
    }

    private static func pendingRecords(assistant: (TimeInterval, [[String: Any]]) -> [String: Any], use: (String, String, [String: Any]) -> [String: Any], result: (String, String, TimeInterval, [String: Any]) -> [String: Any]) -> [[String: Any]] {
        let file = "\(conversationFolder)/Sources/Export.swift"
        let call: [String: Any]
        switch UserDefaults.standard.string(forKey: "snapshotConversationPending") ?? "" {
        case "bash": call = use("tp", "Bash", ["command": "rm -rf .build && swift build -c release 2>&1 | tail -20", "description": "Clean and rebuild in release mode"])

        case "edit": call = use("tp", "Edit", ["file_path": file, "old_string": "let formatter = DateFormatter()\nformatter.dateFormat = \"yyyy-MM-dd\"\nreturn rows.map { formatter.string(from: $0.date) }", "new_string": "let formatter = DateFormatter()\nformatter.dateFormat = \"yyyy-MM-dd\"\nformatter.timeZone = TimeZone(identifier: \"UTC\")\nreturn rows.map { formatter.string(from: $0.date) }"])

        case "question": call = use("tp", "AskUserQuestion", ["questions": [["question": "Which time zone should the export use?", "header": "Zone", "multiSelect": false, "options": [["label": "Europe/Stockholm", "description": "Matches the Mac the export is built on"], ["label": "UTC", "description": "Matches the CI runner"], ["label": "Per account", "description": "Read it from each account's settings"]]]]])

        case "questions": call = use("tp", "AskUserQuestion", ["questions": [["question": "Which format should the export use?", "header": "Format", "multiSelect": false, "options": [["label": "CSV", "description": "Opens in any spreadsheet"], ["label": "JSON", "description": "Keeps nested fields"]]], ["question": "Which fields should it include?", "header": "Fields", "multiSelect": true, "options": [["label": "Name"], ["label": "Email"], ["label": "Plan", "description": "The account's plan name"]]]]])

        case "previews": call = use("tp", "AskUserQuestion", ["questions": [["question": "Which layout should the export use?", "header": "Layout", "multiSelect": false, "options": [["label": "Flat", "description": "One row per entry", "preview": "date,name,plan\n2026-12-01,Ada,pro\n2026-12-02,Lin,free"], ["label": "Nested", "description": "Grouped by account", "preview": "{\n  \"ada\": [\"2026-12-01\"],\n  \"lin\": [\"2026-12-02\"]\n}"]]]]])

        case "planless": call = use("tp", "ExitPlanMode", [:])

        case "plan": call = use("tp", "ExitPlanMode", ["plan": "## Plan\n\n1. Add a `planName` column to `Row`\n2. Fill it in `exportRows(for:)` from the account\n3. Update the CSV header and the two export tests\n\nNothing else reads `Row`, so the change stays inside `Export.swift` and `ExportTests.swift`.\n\n```swift\nlet planName: String\n```"])

        default: return []
        }
        return [result("t9", "1\tdocs", 1, [:]), assistant(2, [call])]
    }

    private static func fakeConversationLive(status: String, waitingFor: String?, updatedSecondsAgo: Double) -> LiveSession? {
        let started = Int(conversationStart.timeIntervalSince1970 * 1000) - 60_000
        let updated = Int((Date.now.timeIntervalSince1970 - updatedSecondsAgo) * 1000)
        let waiting = waitingFor.map { #","waitingFor":"\#($0)""# } ?? ""
        let isCompacting = status == "compacting"
        var live = try? JSONDecoder().decode(LiveSession.self, from: Data(#"{"pid":\#(getpid()),"sessionId":"\#(conversationSession)","cwd":"\#(conversationFolder)","status":"\#(isCompacting ? "busy" : status)"\#(waiting),"statusUpdatedAt":\#(updated),"startedAt":\#(started),"version":"2.1.332"}"#.utf8))
        live?.isCompacting = isCompacting
        return live
    }

    private static var conversationComposer: ComposerTextView? {
        func descendants(_ view: NSView) -> [NSView] { view.alphaValue > 0 ? [view] + view.subviews.flatMap(descendants) : [] }
        return NSApp.windows.lazy.compactMap(\.contentView).flatMap(descendants).compactMap { $0 as? ComposerTextView }.first
    }

    private static func answerChoice(_ step: String, _ argument: String, store: Store, tab: Tab, shown: (waitingFor: String?, since: Double?)?) async {
        guard step == "answers" else {
            store.conversationModels[tab.id]?.answer(RemoteKey(rawValue: "digit\(argument)") ?? .digit1, waitingFor: shown?.waitingFor, since: shown?.since)
            return
        }

        let picks = argument.split(separator: ";", omittingEmptySubsequences: false).map { segment in
            segment.hasPrefix("t:") ? RemoteQuestion.Answer(other: String(segment.dropFirst(2))) : RemoteQuestion.Answer(picked: segment.split(separator: ",").compactMap { Int($0) })
        }
        let live = store.liveBySession[conversationSession]
        guard case let .questions(questions)? = store.conversationModels[tab.id]?.approval(for: live, harness: .claude), let steps = RemoteQuestion.steps(answering: questions, with: picks) else { return print("  answers: no question set") }

        await store.conversationModels[tab.id]?.answer(steps, waitingFor: shown?.waitingFor, since: shown?.since)
    }

    private static func wheel(over boxes: [NSScrollView], in scroll: NSScrollView, document: NSView) async -> Bool {
        guard let window = scroll.window, !boxes.isEmpty, let windowNumber = CGEventField(rawValue: 51),
              let setWindowLocation = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation").map({ unsafeBitCast($0, to: (@convention(c) (CGEvent, CGPoint) -> Void).self) })
        else { return false }

        var passed = true
        for box in boxes {
            let centred = scroll.contentView.bounds.offsetBy(dx: 0, dy: document.convert(box.bounds, from: box).midY - scroll.contentView.bounds.midY)
            scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(centred).origin)
            scroll.reflectScrolledClipView(scroll.contentView)
            try? await Task.sleep(for: .milliseconds(400))
            let start = box.convert(NSPoint(x: box.bounds.midX, y: box.bounds.midY), to: nil)
            for _ in 0..<10 {
                guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 2, wheel2: 0, wheel3: 0) else { return false }

                wheel.setIntegerValueField(windowNumber, value: Int64(window.windowNumber))
                setWindowLocation(wheel, CGPoint(x: start.x, y: window.frame.height - start.y))
                if let event = NSEvent(cgEvent: wheel) { NSApp.postEvent(event, atStart: false) }
                try? await Task.sleep(for: .milliseconds(16))
            }
            try? await Task.sleep(for: .milliseconds(500))
            let moved = start.y - box.convert(NSPoint(x: box.bounds.midX, y: box.bounds.midY), to: nil).y
            let scrollsItself = (box.documentView?.frame.height ?? 0) > box.contentView.bounds.height + 1
            let isRight = scrollsItself || abs(moved - 20) <= 1
            print("wheel over \(Int(box.frame.width))x\(Int(box.frame.height)) \(scrollsItself ? "scrolls itself" : isRight ? "PASS" : "FAIL"), row moved \(moved)")
            passed = passed && isRight
        }
        return passed
    }

    private static func previewFirstPromptImage(store: Store, tab: Tab) async {
        guard let model = store.conversationModels[tab.id], let prompt = model.turns.lazy.compactMap(\.prompt).first(where: { $0.images != nil }) else { return }

        if let data = await model.promptImage(entryID: prompt.id, index: 0) { ConversationImagePreview.shared.showOriginal(data) }
    }

    private static func appendSlashRecords(_ argument: String) {
        let parts = argument.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        let stamp = { Date.now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
        let base: [String: Any] = ["type": "system", "subtype": "local_command", "sessionId": conversationSession, "cwd": conversationFolder, "isMeta": false]
        let call = "<command-name>/\(parts[0])</command-name>\n            <command-message>\(parts[0])</command-message>\n            <command-args>\(parts[1])</command-args>"
        let output = "<local-command-stdout>\(parts[2])</local-command-stdout>"
        let records = [
            base.merging(["uuid": UUID().uuidString, "timestamp": stamp(), "content": call]) { $1 },
            base.merging(["uuid": UUID().uuidString, "timestamp": stamp(), "content": output, "commandRun": ["command": parts[0], "args": parts[1]]]) { $1 },
        ]
        let data = records.compactMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys, .withoutEscapingSlashes]) }.reduce(into: Data()) { $0.append($1); $0.append(10) }
        guard let handle = try? FileHandle(forWritingTo: conversationTranscript) else { return }

        handle.seekToEndOfFile()
        handle.write(data)
        try? handle.close()
    }

    private static func scrollComposer(to fraction: Double) {
        guard let scrollView = conversationComposer?.enclosingScrollView, let documentView = scrollView.documentView else { return }

        let travel = max(0, documentView.frame.height - scrollView.contentView.bounds.height)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: travel * fraction))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        print("composerscroll \(fraction) origin \(scrollView.contentView.bounds.origin.y) of \(travel)")
    }

    private static func appendQueuedChunk(_ argument: String) async -> Bool {
        guard let split = argument.lastIndex(of: ":"), split != argument.startIndex, argument.index(after: split) != argument.endIndex else {
            print("queuedchunk FAIL expected text and PNG path")
            return false
        }

        let text = String(argument[..<split])
        let png = URL(filePath: String(argument[argument.index(after: split)...]))
        do {
            let image = try Data(contentsOf: png).base64EncodedString()
            let date = Date.now
            let callID = UUID().uuidString
            let resultID = UUID().uuidString
            let promptID = UUID().uuidString
            let call = try conversationRecord(id: callID, type: "assistant", date: date, blocks: [
                ["type": "tool_use", "name": "Bash", "id": "qc1", "input": ["command": "yes 'queued chunk fixture' | head -n 7000"]],
            ])
            let output = String(repeating: "queued chunk fixture\n", count: 7000)
            let common: [String: Any] = ["sessionId": conversationSession, "cwd": conversationFolder, "timestamp": date.addingTimeInterval(0.7).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))]
            let prompt: [[String: Any]] = [
                ["type": "text", "text": text],
                ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": image]],
            ]
            let records: [[String: Any]] = [
                ["type": "queue-operation", "operation": "enqueue", "content": text],
                [
                    "type": "user", "uuid": resultID, "parentUuid": callID,
                    "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": "qc1", "content": output]]],
                    "toolUseResult": ["stdout": output, "stderr": "", "interrupted": false],
                ],
                [
                    "type": "attachment", "uuid": promptID, "parentUuid": resultID,
                    "attachment": ["type": "queued_command", "prompt": prompt, "commandMode": "prompt", "imagePasteIds": [1], "origin": ["kind": "human"], "humanTurn": true],
                ],
                [
                    "type": "attachment", "uuid": UUID().uuidString, "parentUuid": promptID,
                    "attachment": ["type": "turn_reminder", "rendered": ["<system-reminder>A new user prompt was queued.</system-reminder>"]],
                ],
                ["type": "queue-operation", "operation": "remove", "content": text],
            ]
            let chunk = try records.reduce(into: Data()) { data, record in
                try data.append(JSONSerialization.data(withJSONObject: common.merging(record) { $1 }, options: [.sortedKeys, .withoutEscapingSlashes]))
                data.append(10)
            }
            let handle = try FileHandle(forWritingTo: conversationTranscript)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: call)
            try await Task.sleep(for: .milliseconds(700))
            try handle.seekToEnd()
            try handle.write(contentsOf: chunk)
            return true
        } catch {
            print("queuedchunk FAIL \(error)")
            return false
        }
    }

    private static func probeBlankViewport(_ label: String, turns: Int) -> Bool {
        guard let metrics = ConversationProbe.scrollMetrics else {
            print("blankprobe \(label) FAIL scroll metrics unavailable")
            return false
        }

        let visibleRows = ConversationProbe.visibleRows
        print("blankprobe \(label) offset \(Int(metrics.offset)) content \(Int(metrics.content)) container \(Int(metrics.container)) bottomInset \(Int(metrics.bottomInset)) atBottom \(metrics.isAtBottom) turns \(turns) visibleRows \(visibleRows)")
        if metrics.isBlank(turns: turns) || TranscriptScroll.hasNoVisibleRows(turns: turns, visibleRows: visibleRows) {
            print("blankprobe \(label) FAIL blank viewport")
            return false
        }

        print("blankprobe \(label) PASS")
        return true
    }

    // swiftlint:disable:next cyclomatic_complexity
    private static func driveConversation(_ script: String, store: Store, tab: Tab, rawLog: String?, save: (String) -> Void) async -> Bool {
        func descendants(_ view: NSView) -> [NSView] { view.alphaValue > 0 ? [view] + view.subviews.flatMap(descendants) : [] }
        var passed = true
        var shown = store.liveBySession[conversationSession].map { (waitingFor: $0.waitingFor, since: $0.statusUpdatedAt) }
        let state = {
            let live = store.liveBySession[conversationSession]
            let model = store.conversationModels[tab.id]
            print("  state: status \(live?.status ?? "none") updated \(live?.statusUpdatedAt.map { Int($0) % 100_000 } ?? -1), waitingFor \(live?.waitingFor ?? "none"), shows conversation \(store.selectedShowsConversation), suspended \(store.conversationSuspended.contains(tab.id)), draft \(model?.draft.text.debugDescription ?? "-") files \(model?.draft.files.map(\.lastPathComponent) ?? []), pending \(model?.pending.map(\.text) ?? []), notice \(model?.notice ?? "none")")
        }
        let log = {
            guard let rawLog, let data = FileManager.default.contents(atPath: rawLog) else { return print("  log: empty") }

            print("  log: \(data.map { $0 == 0x1B ? "ESC" : $0 == 0x0D ? "CR" : $0 < 0x20 ? "^\($0)" : String(UnicodeScalar($0)) }.joined(separator: " ").replacing("E S C", with: "ESC"))")
        }
        let steps = script.split(separator: "|").map(String.init)
        for (index, step) in steps.enumerated() {
            let (name, argument) = step.firstIndex(of: ":").map { (String(step[..<$0]), String(step[step.index(after: $0)...])) } ?? (step, "")
            print("step \(step)")
            switch name {
            case "type": store.conversationModels[tab.id]?.draft.text = argument

            case "paste": store.conversationModels[tab.id]?.setText(argument)

            case "unclaim": if let index = store.tabs.firstIndex(where: { $0.id == tab.id }) { store.tabs[index].sessionID = nil }

            case "attach": store.conversationModels[tab.id]?.append([URL(fileURLWithPath: argument)])

            case "mark":
                conversationComposer?.window?.makeFirstResponder(conversationComposer)
                conversationComposer?.setMarkedText(argument, selectedRange: NSRange(location: argument.utf16.count, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))

            case "dropfile":
                conversationComposer?.window?.makeFirstResponder(conversationComposer)
                conversationComposer?.insertTokens(for: [URL(fileURLWithPath: argument)])

            case "remove": store.conversationModels[tab.id]?.remove(URL(fileURLWithPath: argument))

            case "send":
                if UserDefaults.standard.string(forKey: "snapshotSubmitDelay") != nil {
                    let model = store.conversationModels[tab.id]
                    Task { await model?.send() }
                } else {
                    await store.conversationModels[tab.id]?.send()
                }

            case "reviewComments":
                let comments = argument.split(separator: ";").enumerated().map { ReviewComment(id: "drive-\($0.offset)", path: "README.md", line: $0.offset + 1, endLine: $0.offset + 1, text: String($0.element), snippet: "") }
                let started = ContinuousClock.now
                let sent = await store.sendReviewPrompt(ReviewComment.prompt(for: comments, branch: "feature", base: "main"), sessionID: conversationSession, noticeIn: ReviewModel(folder: tab.folder))
                print("review comments sent \(sent) in \(ContinuousClock.now - started), conversation shown \(store.selectedShowsConversation)")

            case "startPrompt":
                let started = ContinuousClock.now
                guard let id = store.openSession(.claude, cwd: conversationFolder, pasting: argument), let session = store.tabs.first(where: { $0.id == id })?.sessionID else { break }

                store.fakeLiveSessions = []
                var landed: Duration?
                for tick in 0..<400 {
                    if tick == 15 {
                        store.fakeLiveSessions = [LiveSession(pid: getpid(), sessionId: session, cwd: conversationFolder, status: "idle", statusUpdatedAt: Date.now.timeIntervalSince1970 * 1000, startedAt: Date.now.timeIntervalSince1970 * 1000, version: "2.1.332")]
                    }
                    if store.composerDraft(for: id).value.text == argument {
                        landed = ContinuousClock.now - started
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(25))
                }
                print("start prompt in composer after \(landed.map(String.init(describing:)) ?? "never"), tab open \(store.tabs.contains { $0.id == id })")

            case "decline": if let model = store.conversationModels[tab.id] { Task { await model.decline(waitingFor: shown?.waitingFor, since: shown?.since) } }

            case "stop": store.conversationModels[tab.id]?.interrupt()

            case "segment": store.sidebarSegment = argument == "prs" ? .pullRequests : SidebarSegment(rawValue: argument) ?? .sessions

            case "allow": store.conversationModels[tab.id]?.answer(.digit1, waitingFor: shown?.waitingFor, since: shown?.since)

            case "deny": store.conversationModels[tab.id]?.answer(.escape, waitingFor: shown?.waitingFor, since: shown?.since)

            case "choose", "answers": await answerChoice(name, argument, store: store, tab: tab, shown: shown)

            case "show": shown = store.liveBySession[conversationSession].map { (waitingFor: $0.waitingFor, since: $0.statusUpdatedAt) }

            case "focusterminal": if let view = tab.terminal.attachedPlatformView { view.window?.makeFirstResponder(view) }

            case "toggleview":
                AppAction.showTerminal.perform(on: store)
                await settle { tab.terminal.isFocused }
                AppAction.showConversation.perform(on: store)

            case "createpr": store.createPullRequest(sessionID: conversationSession, model: ReviewModel(folder: tab.folder))

            case "focusprobe":
                guard let window = tab.terminal.attachedPlatformView?.window else { break }

                let isInTerminal = { (window.firstResponder as? NSView).map { view in tab.terminal.attachedPlatformView.map(view.isDescendant(of:)) ?? false } ?? false }
                let isInConversation = { window.firstResponder is ComposerTextView || window.firstResponder is ConversationNSTextView || store.isConversationTranscriptFocused }
                await settle { isInConversation() && !isInTerminal() }
                let passed = isInConversation() && !isInTerminal()
                print("focusprobe \(argument) \(passed ? "PASS" : "FAIL"): responder \(LayoutAudit.responderName(in: window)), transcript focused \(store.isConversationTranscriptFocused), in terminal \(isInTerminal())")

            case "status" where tab.agent != .claude:
                let now = Date.now.timeIntervalSince1970 * 1000
                store.fakeLiveSessions = [LiveSession(pid: 0, sessionId: tab.sessionID ?? "", cwd: conversationFolder, kind: "tab", status: argument, statusUpdatedAt: now, startedAt: now, observesWaiting: true)]
                store.refreshLive()

            case "status":
                let parts = argument.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                store.fakeLiveSessions = fakeConversationLive(status: parts[0], waitingFor: parts.count > 1 ? parts[1] : nil, updatedSecondsAgo: 20).map { [$0] } ?? []
                store.refreshLive()

            case "restamp":
                store.fakeLiveSessions = store.fakeLiveSessions.compactMap { fakeConversationLive(status: $0.status ?? "idle", waitingFor: $0.waitingFor, updatedSecondsAgo: 1) }
                store.refreshLive()

            case "click":
                let point = argument.split(separator: ",").compactMap { Double($0) }
                guard point.count == 2, let window = conversationComposer?.window else { break }

                let location = NSPoint(x: point[0], y: window.frame.height - point[1])
                await click(from: location, to: location, in: window)

            case "scrollkey":
                let codes: [String: (code: UInt16, character: Int, flags: NSEvent.ModifierFlags)] = ["home": (115, NSHomeFunctionKey, .function), "end": (119, NSEndFunctionKey, .function), "pageup": (116, NSPageUpFunctionKey, .function), "pagedown": (121, NSPageDownFunctionKey, .function), "cmddown": (125, NSDownArrowFunctionKey, [.function, .numericPad, .command]), "letter": (4, 0x68, []), "escape": (53, 0x1B, []), "return": (36, 0x0D, [])]
                guard let window = conversationComposer?.window, let content = window.contentView, let key = codes[argument], let characters = UnicodeScalar(key.character).map(String.init) else { break }

                if let text = descendants(content).lazy.compactMap({ $0 as? ConversationNSTextView }).first(where: { !$0.visibleRect.isEmpty }) { window.makeFirstResponder(text) }
                NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: key.flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: key.code).map(window.sendEvent)
                try? await Task.sleep(for: .milliseconds(700))
                print("scrollkey \(argument) first responder \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "none") draft \(store.conversationModels[tab.id]?.draft.text.debugDescription ?? "-") offset \(ConversationProbe.scrollMetrics.map { String(Int($0.offset)) } ?? "none") atBottom \(ConversationProbe.scrollMetrics?.isAtBottom ?? false)")

            case "resize":
                guard let window = conversationComposer?.window, let size = window.contentView?.frame.size else { break }

                window.setContentSize(NSSize(width: Double(argument) ?? size.width, height: size.height))

            case "idlescroll":
                guard let scroll = conversationComposer?.window?.contentView.map(descendants)?.lazy.compactMap({ $0 as? ConversationTranscriptScrollView }).first else { break }

                var busy: [String] = []
                for step in 0..<(Int(argument) ?? 60) {
                    let origin = max(-scroll.contentInsets.top, scroll.contentView.bounds.minY - 137)
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: origin))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    try? await Task.sleep(for: .milliseconds(250))
                    let before = ConversationProbe.arrangements
                    try? await Task.sleep(for: .milliseconds(100))
                    if ConversationProbe.arrangements != before { busy.append("\(step):\(ConversationProbe.arrangements - before)") }
                }
                print("idlescroll \(busy.isEmpty ? "PASS" : "FAIL still arranging at rest \(busy.joined(separator: " "))")")
                if !busy.isEmpty { passed = false }

            case "reopen":
                let presentation = store.presentation(of: tab.id)
                let model = presentation.conversation
                store.openShell(cwd: tab.folder)
                presentation.conversation = nil
                try? await Task.sleep(for: .milliseconds(400))
                presentation.conversation = model
                try? await Task.sleep(for: .seconds(1))
                store.activate(tab.sessionID.map { .session($0) } ?? .tab(tab.id))
                try? await Task.sleep(for: .seconds(1))
                let scroll = conversationComposer?.window?.contentView.map(descendants)?.lazy.compactMap { $0 as? ConversationTranscriptScrollView }.first
                let isTicking = scroll.map(descendants)?.contains { $0.layer?.animation(forKey: "frame") != nil } == true
                print("reopen \(isTicking ? "PASS" : "FAIL the working glyph is still")")
                if !isTicking { passed = false }

            case "slowscroll":
                guard let scroll = conversationComposer?.window?.contentView.map(descendants)?.lazy.compactMap({ $0 as? ConversationTranscriptScrollView }).first, let document = scroll.documentView else { break }

                var jumps: [String] = []
                for step in 0..<(Int(argument) ?? 60) {
                    let distance = document.frame.height - scroll.contentView.bounds.minY + 2
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: scroll.contentView.bounds.minY - 2))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    try? await Task.sleep(for: .milliseconds(50))
                    let moved = document.frame.height - scroll.contentView.bounds.minY - distance
                    if abs(moved) > 1 { jumps.append("\(step):\(Int(moved))") }
                }
                print("slowscroll \(jumps.isEmpty ? "PASS" : "FAIL jumped at \(jumps.joined(separator: " "))")")
                if !jumps.isEmpty { passed = false }

            case "wheel":
                let views = conversationComposer?.window?.contentView.map(descendants) ?? []
                guard let scroll = views.lazy.compactMap({ $0 as? ConversationTranscriptScrollView }).first, let document = scroll.documentView else { break }

                if await !wheel(over: descendants(document).compactMap { $0 as? NSScrollView }, in: scroll, document: document) { passed = false }

            case "axtree":
                func labels(_ element: Any) -> [String] {
                    guard let element = element as? any NSAccessibilityProtocol else { return [] }

                    let own = [element.accessibilityLabel(), element.accessibilityValue() as? String].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " = ")
                    return (own.isEmpty ? [] : ["\(element.accessibilityRole()?.rawValue ?? "-") \(own.prefix(60))"]) + (element.accessibilityChildren() ?? []).flatMap(labels)
                }
                NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true, with: "AXEnhancedUserInterface")
                try? await Task.sleep(for: .seconds(1))
                let document = conversationComposer?.window?.contentView.map(descendants)?.lazy.compactMap { $0 as? ConversationNSTextView }.first?.enclosingScrollView?.documentView
                print("ax root \(document.map { String(describing: type(of: $0)) } ?? "none") children \(document?.accessibilityChildren()?.map { String(describing: type(of: $0)) }.prefix(5).joined(separator: ", ") ?? "none")")
                _ = document.map(labels)
                try? await Task.sleep(for: .seconds(1))
                for label in document.map(labels) ?? [] { print("ax \(label.debugDescription)") }

            case "scroll":
                if argument == "top" { ConversationProbe.scrollToTop?() } else { ConversationProbe.scrollToLatest?() }
                try? await Task.sleep(for: .milliseconds(500))

            case "drop":
                store.fakeLiveSessions = []
                store.refreshLive()

            case "snap":
                print("switch visibility at \(argument): toolbar button \(store.canShowConversation), footer \(store.selectedStatusBarIsReachable), suspended \(store.conversationSuspended.contains(tab.id))")
                save(".\(argument).png")

            case "delegate-tasks":
                store.showTasksPane(selecting: delegateTabs[0].id.uuidString)

            case "preview": await previewFirstPromptImage(store: store, tab: tab)

            case "log": log()

            case "slash": appendSlashRecords(argument)

            case "clearwrite": writeClear(prompt: argument, store: store)

            case "submitcleared":
                let outcome = await store.submit(argument, files: [], to: tab.sessionID ?? "")
                print("submit to the cleared session \(outcome)")
                if case .refused = outcome { passed = false }

            case "cleared":
                let model = store.conversationModels[tab.id]
                let prompts = model?.turns.compactMap(\.prompt?.text) ?? []
                let expected = argument.isEmpty ? [] : argument.split(separator: ";").map(String.init)
                let isCleared = model?.turns.count == expected.count && prompts == expected && model?.queued.isEmpty == true && model?.pending.isEmpty == true
                print("cleared \(isCleared ? "PASS" : "FAIL") session \(store.tabs.first { $0.id == tab.id }?.sessionID ?? "none") turns \(model?.turns.count ?? -1) prompts \(prompts) queued \(model?.queued ?? []) pending \(model?.pending.map(\.text) ?? [])")
                if !isCleared { passed = false }

            case "queuedchunk":
                if await !appendQueuedChunk(argument) { passed = false }

            case "blankprobe":
                if !probeBlankViewport(argument, turns: store.conversationModels[tab.id]?.turns.count ?? 0) { passed = false }

            case "dequeueOnly", "recordImages":
                let split = argument.lastIndex(of: ":") ?? argument.endIndex
                let text = String(argument[..<split])
                let blocks = argument[split...].dropFirst().split(separator: ",").compactMap { try? Data(contentsOf: URL(fileURLWithPath: String($0))) }.map { data -> [String: Any] in
                    ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": data.base64EncodedString()]]
                }
                let stamp = Date.now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
                let common: [String: Any] = ["sessionId": conversationSession, "cwd": conversationFolder, "timestamp": stamp]
                let record: [String: Any] = name == "dequeueOnly"
                    ? common.merging(["type": "queue-operation", "operation": "dequeue"]) { $1 }
                    : common.merging(["type": "user", "uuid": UUID().uuidString, "message": ["role": "user", "content": [["type": "text", "text": text]] + blocks]]) { $1 }
                if let line = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes]), let handle = try? FileHandle(forWritingTo: conversationTranscript) {
                    handle.seekToEndOfFile()
                    handle.write(line + Data([10]))
                    try? handle.close()
                }

            case "enqueue", "dequeue", "reply":
                let operation: [String: Any] = name == "reply"
                    ? ["type": "assistant", "uuid": UUID().uuidString, "message": ["role": "assistant", "id": "msg-\(UUID().uuidString)", "model": "claude-sonnet-4-5", "content": [["type": "text", "text": argument]]]]
                    : ["type": "queue-operation", "operation": name, "content": argument]
                let record = operation.merging(["timestamp": Date.now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)), "sessionId": conversationSession, "cwd": conversationFolder]) { $1 }
                var lines = [record]
                if name == "dequeue" {
                    lines.append(["type": "user", "uuid": UUID().uuidString, "timestamp": Date.now.addingTimeInterval(0.01).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)), "sessionId": conversationSession, "cwd": conversationFolder, "message": ["role": "user", "content": argument]])
                }
                let data = lines.compactMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys, .withoutEscapingSlashes]) }.reduce(into: Data()) { $0.append($1); $0.append(10) }
                if let handle = try? FileHandle(forWritingTo: conversationTranscript) {
                    handle.seekToEndOfFile()
                    handle.write(data)
                    try? handle.close()
                }

            case "probe":
                let parts = argument.split(separator: ":", maxSplits: 1).map(String.init)
                let height = NSApp.windows.first?.contentView?.bounds.height ?? 0
                var top: Int?
                for _ in 0..<4 where top == nil && parts.count > 1 {
                    let views = NSApp.windows.lazy.compactMap(\.contentView).flatMap(descendants)
                    top = views.compactMap { $0 as? NSTextView }.first { $0.string.contains(parts[1]) }.map { Int(height - $0.convert($0.bounds, to: nil).maxY) }
                    if top == nil { try? await Task.sleep(for: .milliseconds(250)) }
                }
                print("probe \(parts[0]) statusRowTop \(ConversationProbe.statusRowTop.map { String(Int($0)) } ?? "none")")
                print("probe \(parts[0]) bubbleTop \(top.map(String.init) ?? "none")")

            case "caret":
                guard let textView = conversationComposer, let offset = Int(argument) else { break }

                textView.window?.makeFirstResponder(textView)
                textView.setSelectedRange(NSRange(location: min(max(0, offset), textView.string.utf16.count), length: 0))

            case "caretprobe":
                guard let textView = conversationComposer else {
                    print("caretprobe \(argument) composer unavailable")
                    break
                }

                print("caretprobe \(argument) caret \(textView.selectedRange().location) draftLength \(textView.draftText.utf16.count) fieldLength \(textView.string.utf16.count)")

            case "strike", "echorace": await (name == "strike" ? strikeKeys : echoRace)(argument)

            case "key":
                guard let textView = conversationComposer, let window = textView.window else { break }

                window.makeFirstResponder(textView)
                let keyCode: UInt16 = argument == "tab" ? 48 : argument == "ctrlc" ? 8 : 36
                let characters = argument == "tab" ? "\t" : argument == "ctrlc" ? "\u{3}" : "\r"
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: argument == "ctrlc" ? .control : [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode) else { break }

                window.sendEvent(event)

            case "composerscroll": scrollComposer(to: Double(argument) ?? 0)

            case "shellprobe":
                let completer = conversationComposer?.shellCompleter
                print("shellprobe \(argument) popup \(completer?.isShowing ?? false) rows \(completer?.rows.map(\.item.name) ?? []) field \(conversationComposer?.string.debugDescription ?? "unavailable")")

            case "taskstop": if await !probeTaskStop() { passed = false }

            case "composerprobe":
                print("composerprobe \(argument) field \(conversationComposer?.string.debugDescription ?? "unavailable") draft \(store.conversationModels[tab.id]?.draft.text.debugDescription ?? "-")")
                if let textView = conversationComposer, let clip = textView.enclosingScrollView?.contentView {
                    print("composerprobe \(argument) clip origin \(clip.bounds.minY) height \(clip.bounds.height) document origin \(textView.frame.minY) height \(textView.frame.height) marked \(textView.hasMarkedText())")
                }

            case "keys":
                let parts = argument.split(separator: ":").map(String.init)
                guard let textView = conversationComposer, let clip = textView.enclosingScrollView?.contentView else { break }

                textView.window?.makeFirstResponder(textView)
                let origins = NSMutableArray()
                let recordOrigin: @MainActor () -> Void = { origins.add(clip.bounds.origin.y) }
                clip.postsBoundsChangedNotifications = true
                let observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { _ in
                    MainActor.assumeIsolated { recordOrigin() }
                }
                defer { NotificationCenter.default.removeObserver(observer) }
                for line in 0..<(Int(parts[0]) ?? 40) {
                    for character in "line \(line) of typed text\n" {
                        textView.insertText(String(character), replacementRange: textView.selectedRange())
                        try? await Task.sleep(for: .milliseconds(25))
                    }
                    save(".\(parts[1])-\(line).png")
                }
                let values = origins.compactMap { $0 as? CGFloat }
                let drops = zip(values, values.dropFirst()).count(where: { $1 < $0 })
                print("origins \(values.map { String(format: "%.0f", $0) }.joined(separator: " "))")
                print("origin decreases \(drops), frame height \(clip.frame.height)")

            case "burst":
                let parts = argument.split(separator: ":").map(String.init)
                for frame in 0..<(Int(parts[0]) ?? 8) {
                    save(".\(parts[2])-\(frame).png")
                    try? await Task.sleep(for: .milliseconds(Int(parts[1]) ?? 40))
                }

            default: break
            }
            try? await Task.sleep(for: .milliseconds(name == "wait" ? Int(argument) ?? 500 : name == "burst" || steps.dropFirst(index + 1).first?.hasPrefix("burst:") == true ? 0 : 700))
            state()
        }
        log()
        return passed
    }

    private static func writeClear(prompt: String, store: Store) {
        let stamp = Date.now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        let millis = Int(Date.now.timeIntervalSince1970 * 1000)
        if usesCodexConversation {
            guard !prompt.isEmpty else { return }

            let id = "6c45d371-1d47-4832-ad10-e67d89bf0db2"
            let lines = [
                #"{"timestamp":"\#(stamp)","type":"session_meta","payload":{"id":"\#(id)","cwd":"\#(conversationFolder)","timestamp":"\#(stamp)","originator":"codex-tui","thread_source":"user"}}"#,
                #"{"timestamp":"\#(stamp)","type":"event_msg","payload":{"type":"user_message","message":"\#(prompt)"}}"#,
            ]
            try? (lines.joined(separator: "\n") + "\n").write(to: Store.codexDirectory.appending(path: "sessions/2026/01/02/rollout-2026-01-02T11-00-00-\(id).jsonl"), atomically: true, encoding: .utf8)
        } else if usesAntigravityConversation {
            let id = "95f6b724-5931-4c3e-8f1a-eddc9b9e5d82"
            let directory = Store.antigravityDirectory
            let logs = directory.appending(path: "brain/\(id)/.system_generated/logs")
            let history = prompt.isEmpty
                ? #"{"display":"/clear","timestamp":\#(millis),"workspace":"\#(conversationFolder)","conversationId":"\#(antigravityConversationSession)","type":"slash_command"}"#
                : #"{"display":"\#(prompt)","timestamp":\#(millis),"workspace":"\#(conversationFolder)","conversationId":"\#(id)"}"#
            try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: directory.appending(path: "conversations/\(id).db").path, contents: Data())
            if let handle = try? FileHandle(forWritingTo: directory.appending(path: "history.jsonl")) {
                handle.seekToEndOfFile()
                handle.write(Data((history + "\n").utf8))
                try? handle.close()
            }
            if !prompt.isEmpty {
                try? (#"{"step_index":0,"type":"USER_INPUT","status":"DONE","created_at":"\#(stamp)","content":"<USER_REQUEST>\n\#(prompt)\n</USER_REQUEST>"}"# + "\n").write(to: logs.appending(path: "transcript_full.jsonl"), atomically: true, encoding: .utf8)
            }
        } else {
            let id = "conversation-cleared"
            let common = #""sessionId":"\#(id)","cwd":"\#(conversationFolder)","timestamp":"\#(stamp)""#
            let marker = [
                #"{"type":"user","uuid":"clear-1",\#(common),"message":{"role":"user","content":"<command-name>/clear</command-name>\n<command-message>clear</command-message>\n<command-args></command-args>"}}"#,
                #"{"type":"system","subtype":"local_command","uuid":"clear-2","parentUuid":"clear-1",\#(common),"content":"<local-command-stdout></local-command-stdout>"}"#,
            ]
            let next = prompt.isEmpty ? [] : [
                #"{"type":"user","uuid":"clear-3","parentUuid":"clear-2",\#(common),"message":{"role":"user","content":"\#(prompt)"}}"#,
                #"{"type":"assistant","uuid":"clear-4","parentUuid":"clear-3",\#(common),"message":{"role":"assistant","content":[{"type":"text","text":"On it."}]}}"#,
            ]
            try? ((marker + next).joined(separator: "\n") + "\n").write(to: conversationTranscript.deletingLastPathComponent().appending(path: "\(id).jsonl"), atomically: true, encoding: .utf8)
            if prompt.isEmpty {
                let claude = Process()
                claude.executableURL = URL(filePath: "/bin/sleep")
                claude.arguments = ["30"]
                try? claude.run()
                store.fakeLiveSessions = [LiveSession(pid: claude.processIdentifier, sessionId: id, cwd: conversationFolder, status: "idle", statusUpdatedAt: Double(millis), startedAt: Double(millis), version: "2.1.332")]
                store.refreshLive()
            }
        }
        store.refresh()
    }

    private static func driveEarlier(_ argument: String, store: Store, tab: Tab, save: (String) -> Void) async {
        func descendants(_ view: NSView) -> [NSView] { view.alphaValue > 0 ? [view] + view.subviews.flatMap(descendants) : [] }
        let model = store.conversationModels[tab.id]
        let windowHeight = { NSApp.windows.first?.contentView?.bounds.height ?? 0 }
        let texts = { NSApp.windows.lazy.compactMap(\.contentView).flatMap(descendants).compactMap { $0 as? NSTextView }.filter { view in ["Prompt ", "Reply ", "Done "].contains { view.string.hasPrefix($0) } } }
        let top = { (view: NSTextView) in Int(windowHeight() - view.convert(view.bounds, to: nil).maxY) }
        let firstVisible = {
            guard let first = texts().filter({ !$0.visibleRect.isEmpty }).min(by: { top($0) < top($1) }) else { return (key: "", text: "none") }

            return (key: String(first.string.prefix(28)), text: "\(first.string.prefix(28).debugDescription) top \(top(first))")
        }
        let position = { (key: String) in texts().first { $0.string.hasPrefix(key) }.map { "\(key.debugDescription) top \(top($0))" } ?? "\(key.debugDescription) not mounted" }
        let summary = { "turns \(model?.turns.count ?? 0), dividers \(model?.turns.count(where: \.isCompaction) ?? 0), more before offset \(model?.earlierStart.map(String.init) ?? "none")" }
        if argument == "turns" { return print(summary()) }

        if argument == "auto" {
            ConversationProbe.scrollToTop?()
            try? await Task.sleep(for: .milliseconds(6000))
            print("autoearlier \(summary())")
            return save(".autoearlier.png")
        }

        ConversationProbe.pausesAutoLoad = true
        for round in 1...(Int(argument) ?? 1) {
            ConversationProbe.scrollToTop?()
            try? await Task.sleep(for: .milliseconds(800))
            let before = firstVisible()
            let turnsBefore = model?.turns.count ?? 0
            save(".earlier-\(round)-top.png")
            let started = ContinuousClock.now
            await ConversationProbe.loadEarlier?()
            let took = ContinuousClock.now - started
            try? await Task.sleep(for: .milliseconds(800))
            print("earlier \(round): first visible before \(before.text), after \(position(before.key)), turns \(turnsBefore) to \(model?.turns.count ?? 0), more before offset \(model?.earlierStart.map(String.init) ?? "none"), load took \(took)")
            save(".earlier-\(round).png")
        }
        ConversationProbe.pausesAutoLoad = false
    }

    private static func press(_ characters: String, keyCode: UInt16, in window: NSWindow) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode) else { return }

        window.sendEvent(event)
    }

    private static func echoRace(_ argument: String) async {
        let parts = argument.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let textView = conversationComposer, let window = textView.window, let settle = Int(parts[2]) else { return }

        window.makeFirstResponder(textView)
        for character in parts[0] { press(String(character), keyCode: 0, in: window) }
        try? await Task.sleep(for: .milliseconds(settle))
        for _ in parts[0] { press("\u{7F}", keyCode: 51, in: window) }
        for character in parts[1] { press(String(character), keyCode: 0, in: window) }
        press("\r", keyCode: 36, in: window)
        try? await Task.sleep(for: .milliseconds(settle * 4))
        print("echorace field \(textView.string.debugDescription) probe \(textView.string.isEmpty ? "PASS" : "FAIL")")
    }

    private static func strikeKeys(_ argument: String) async {
        let parts = argument.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let textView = conversationComposer, let window = textView.window, let gap = Int(parts[1]), let expected = Int(parts[2]) else { return }

        window.makeFirstResponder(textView)
        for character in parts[0] {
            let characters = String(character)
            press(characters, keyCode: 0, in: window)
            try? await Task.sleep(for: .milliseconds(gap))
        }
        try? await Task.sleep(for: .milliseconds(600))
        let caret = textView.selectedRange().location
        print("strike caret \(caret) expected \(expected) text \(textView.string.debugDescription) probe \(caret == expected ? "PASS" : "FAIL")")
    }

    static func captureConversation(store: Store, window: NSWindow, output: URL) async {
        let width = UserDefaults.standard.double(forKey: "snapshotConversationWidth")
        let height = UserDefaults.standard.double(forKey: "snapshotConversationHeight")
        window.setContentSize(NSSize(width: width > 0 ? width : 1100, height: height > 0 ? height : 900))
        let save = { (suffix: String) in
            guard let image = image(of: window) else { return }

            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output.path + suffix))
        }
        let status = UserDefaults.standard.string(forKey: "snapshotConversationStatus") ?? (showsEmptyConversation || showsQuotes || showsTools || showsLongCode || showsWideTable || showsWatching || showsSlashCommands || showsSlashRows || showsNotices || showsShellCompletions ? "idle" : "busy")
        let rawLog = UserDefaults.standard.string(forKey: "snapshotConversationRawLog")
        let title = UserDefaults.standard.string(forKey: "snapshotTerminalTitle") ?? (showsCodexApproval ? "[ ! ] Action Required" : showsCodexTasks ? "Ready" : "")
        let bracketed = UserDefaults.standard.string(forKey: "snapshotConversationRawBracketed") != "NO"
        let command = rawLog.map { "/bin/zsh -c 'stty raw -echo; \(bracketed ? "printf \"\\033[?2004h\";" : "") exec cat >> \"\($0)\"'" } ?? "/bin/zsh -c 'printf \"\\033]0;\(title)\\007\"; echo the terminal is still running; sleep 600'"
        store.openShell(cwd: conversationFolder, command: command)
        let agent: Agent = usesCodexConversation ? .codex : usesAntigravityConversation ? .antigravity : .claude
        let sessionID = switch agent {
        case .claude: conversationSession
        case .codex: codexConversationSession
        case .antigravity: antigravityConversationSession
        }
        store.tabs.replaceAll(store.tabs.map { $0.id == store.selectedTabID ? Tab(id: $0.id, kind: .claude, cwd: conversationFolder, sessionID: sessionID, agent: agent, terminal: $0.terminal) : $0 })
        let waitingFor = UserDefaults.standard.string(forKey: "snapshotConversationWaitingFor") ?? "permission prompt"
        if UserDefaults.standard.bool(forKey: "snapshotConversationTerminalTask"), let parent = store.selectedTabID {
            store.openShell(cwd: conversationFolder, command: "/bin/sh -c 'exec /bin/sleep 600'", parent: parent, taskTitle: "npm run dev")
            store.activate(.tab(parent))
        }
        if usesCodexConversation {
            seedCodexConversationFixture()
            if showsCodexTasks {
                store.fakeTerminalTasks[codexConversationSession] = [
                    RemoteTask(id: "fixture-shell", kind: RemoteTask.shell, title: "swift test --filter ExportTests", started: .now - 50, command: "swift test --filter ExportTests"),
                ]
            }
            store.refresh()
        } else if usesAntigravityConversation {
            if showsAntigravityApproval {
                let now = Date.now.timeIntervalSince1970 * 1000
                store.fakeLiveSessions = [
                    LiveSession(pid: 0, sessionId: sessionID, cwd: conversationFolder, kind: "tab", status: "waiting", waitingFor: WaitingReason.permissionPrompt, statusUpdatedAt: now, startedAt: now, observesWaiting: true),
                ]
            }
            store.refresh()
        } else {
            store.fakeLiveSessions = fakeConversationLive(status: status, waitingFor: status == "waiting" ? waitingFor : nil, updatedSecondsAgo: 20).map { [$0] } ?? []
        }
        store.refreshLive()
        seedDelegates(store: store)
        await markStaleSessions(store: store, window: window, output: output)
        guard let tab = store.tabs.first(where: { $0.id == store.selectedTabID }) else { exit(1) }

        let surface = { (label: String) in
            let view = tab.terminal.attachedPlatformView.map { "\(ObjectIdentifier($0))" } ?? "none"
            print("terminal surface \(label): view \(view), visible \(tab.terminal.isSurfaceVisible), shows conversation \(store.selectedShowsConversation), conversation models \(store.conversationModels.count)")
        }
        try? await Task.sleep(for: .seconds(1))
        surface("before")
        print("switch visibility: toolbar button \(store.canShowConversation), footer \(store.selectedStatusBarIsReachable)")
        if UserDefaults.standard.bool(forKey: "snapshotPerf") {
            await measureConversationPerformance(store: store, tab: tab, window: window, canStream: agent == .claude)
            flushDisplay(window)
            save("")
            ProcessAncestry.hangUpDescendants()
            print("conversation performance complete")
            exit(0)
        }
        AppAction.showConversation.perform(on: store)
        let deadline = Date.now + 20
        while Date.now < deadline, store.conversationModels[tab.id].map({ showsEmptyConversation ? !$0.hasLoaded : $0.turns.isEmpty }) ?? true {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let slashText = UserDefaults.standard.string(forKey: "snapshotConversationSlashText") ?? "/co"
        if showsSlashCommands { store.conversationModels[tab.id]?.setText(slashText.replacing("|", with: "")) }
        if showsShellCompletions { store.conversationModels[tab.id]?.setText(showsShellFileCompletion ? "!ls " : "!git ch") }
        try? await Task.sleep(for: .seconds(2))
        let composer = conversationComposer
        if showsSlashCommands, let composer, let caret = slashText.firstIndex(of: "|") {
            composer.window?.makeFirstResponder(composer)
            composer.setSelectedRange(NSRange(location: slashText.distance(from: slashText.startIndex, to: caret), length: 0))
            composer.refreshCompletions()
            try? await Task.sleep(for: .seconds(1))
        }
        if UserDefaults.standard.bool(forKey: "snapshotHideSessions") {
            window.contentView.flatMap(sidebarSplitController)?.toggleSidebar(nil)
            try? await Task.sleep(for: .seconds(1))
        }
        surface("in conversation")
        if showsWorktrees {
            let folder = store.tabs.first { $0.id == tab.id }?.folder ?? "-"
            let branch = await ReviewGit.branchSummary(in: folder)?.branch ?? "-"
            print("worktree follow: tab folder \(folder), branch chip \(branch), summary cwd \(store.sessionsByID[conversationSession]?.cwd ?? "-"), summary branch \(store.sessionsByID[conversationSession]?.branch ?? "-")")
        }
        if let command = UserDefaults.standard.string(forKey: "snapshotConversationQueuedShell") {
            store.conversationModels[tab.id]?.show(pending: "!\(command)", sentAt: .now)
            try? await Task.sleep(for: .seconds(1))
        }
        if UserDefaults.standard.string(forKey: "snapshotConversationQueuedShellRemount") != nil, let model = store.conversationModels[tab.id] {
            let command = UserDefaults.standard.string(forKey: "snapshotConversationQueuedShellRemount") ?? ""
            model.show(pending: "!\(command)", sentAt: .now)
            try? await Task.sleep(for: .seconds(1))
            model.stop()
            model.start()
            try? await Task.sleep(for: .seconds(1))
            print("queued shell rows \(model.queued.count { PendingPrompts.queuedShellCommand($0, pending: model.pending) != nil }) of \(model.queued.count) queued")
        }
        if UserDefaults.standard.bool(forKey: "snapshotConversationOverlappingShells") {
            store.conversationModels[tab.id]?.show(pending: "!rm -rf ~/Library/Caches/org.swift.swiftpm ~/.cache/huggingface", sentAt: .now.addingTimeInterval(-7))
            try? await Task.sleep(for: .seconds(1))
        }
        if showsSlashCommands { save(".slash-open.png") }
        if showsSlashCommands, UserDefaults.standard.bool(forKey: "snapshotConversationSlashAccept"), let composer {
            print("slash accepted \(composer.slashPicker?.accept() == true || composer.filePicker?.accept() == true)")
            try? await Task.sleep(for: .seconds(1))
            print("slash text \(composer.string.debugDescription) caret \(composer.selectedRange().location)")
            save(".slash-accepted.png")
        }
        print("switch visibility: toolbar button \(store.canShowConversation), footer \(store.selectedStatusBarIsReachable)")
        if let model = store.conversationModels[tab.id] {
            if showsWatching { print("conversation watch \(model.pullRequestWatch?.title ?? "none")") }
            print("conversation shows \(model.entryCount) entries in \(model.turns.count) turns, \(model.tasks.count) running tasks, queued \(model.queued.count), context \(model.context.map { "\($0.model) \($0.tokens ?? 0) tokens" } ?? "none")")
            for turn in model.turns {
                let parts = turn.parts.map { part -> String in
                    switch part {
                    case let .reply(entry): "reply(\(entry.text.prefix(24)))"
                    case let .work(calls): "work(\(calls.map { "\($0.displayName) \($0.arguments.prefix(24)) -> \($0.resultSummary?.text ?? "open")" }.joined(separator: "; ")))"
                    case let .cards(calls): "cards(\(calls.map { "\($0.cardTitle) \($0.isBackgroundShell ? "shell" : "agent")" }.joined(separator: "; ")))"
                    }
                }
                print("  turn \(turn.prompt?.text.prefix(30) ?? "no prompt") | duration \(turn.duration.map { $0.formatted() } ?? "-") | changes \(turn.fileChanges.map { "\($0.files) files +\($0.added ?? 0) -\($0.removed ?? 0)" } ?? "none") | \(parts.joined(separator: ", "))")
            }
            for task in model.tasks { print("  running \(task.kind) \(task.title) \(task.agentType ?? "")") }
            if UserDefaults.standard.bool(forKey: "snapshotConversationWaiting") {
                let wait = model.backgroundWait(with: store.liveBySession[conversationSession])
                let expected = UserDefaults.standard.bool(forKey: "snapshotConversationScriptAgents") ? "3 agents and 2 shells" : "1 agent and 2 shells"
                print("status line \(wait?.title ?? "Working") probe \(wait?.tasks == expected ? "PASS" : "FAIL")")
            }
            if UserDefaults.standard.bool(forKey: "snapshotConversationStopProcessShell"), let shell = processShell, let id = model.processShellIDs.first {
                let before = model.tasks.count
                print("stop process shell \(id): rows \(before), running \(shell.isRunning)")
                model.stopProcessShell(id)
                let deadline = Date.now + 6
                while shell.isRunning || model.processShellIDs.contains(id), Date.now < deadline {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                print("stopped process shell \(id): rows \(model.tasks.count), running \(shell.isRunning), signal \(shell.terminationReason == .uncaughtSignal)")
            }
        }
        if UserDefaults.standard.string(forKey: "snapshotConversationOpenTask") != nil {
            let taskPaneDeadline = Date.now + 3
            while store.shownPane != .tasks, Date.now < taskPaneDeadline {
                try? await Task.sleep(for: .milliseconds(50))
            }
            print("task row opened pane \(store.shownPane?.rawValue ?? "none"), selected \(store.selectedBackgroundTask(in: store.backgroundTasks)?.id ?? "none")")
            if store.shownPane != .tasks {
                FileHandle.standardError.write(Data("snapshot: conversation task row did not open the Background Tasks pane\n".utf8))
                exit(1)
            }
        }
        if UserDefaults.standard.bool(forKey: "snapshotConversationSubagent") {
            if showsCodexTasks {
                store.conversationModels[tab.id]?.openAgent(agentID: codexConversationChild, toolUseID: "fixture-agent")
            } else {
                store.conversationModels[tab.id]?.openAgent(agentID: "agent-docs", toolUseID: "t8")
            }
            try? await Task.sleep(for: .seconds(1))
        }
        probeDelegates(store: store, tab: tab)
        await showDelegate(tab: tab, store: store)
        if UserDefaults.standard.bool(forKey: "snapshotConversationSubagentTab") { await probeSubagentTab(store: store, tab: tab, save: save) }
        if let mode = UserDefaults.standard.string(forKey: "snapshotAgentChrome") { await driveAgentChrome(mode, store: store, tab: tab, save: save) }
        if let mode = UserDefaults.standard.string(forKey: "snapshotHandoff") { await driveHandoff(mode, store: store, tab: tab, save: save) }
        await settleExpectedResponder(in: window)
        save(".conversation.png")
        if showsAntigravityTasks {
            print("antigravity background tasks \(store.backgroundTasks.map(\.title))")
        }
        if let turnsBack = UserDefaults.standard.string(forKey: "snapshotConversationScrolledUp").flatMap(Int.init), let id = store.conversationModels[tab.id]?.turns.dropLast(turnsBack).last?.id {
            ConversationProbe.scrollToTurnBottom?(id)
            try? await Task.sleep(for: .seconds(1))
            save(".scrolled.png")
        }
        if let query = UserDefaults.standard.string(forKey: "snapshotConversationFind") {
            await driveConversationFind(query, store: store, save: save)
        }
        if probesSeparateWindow { await captureSeparateWindow(store: store, window: window, output: output) }
        if UserDefaults.standard.bool(forKey: "snapshotConversationCursor") {
            await testConversationCursor(window: window)
        }
        if UserDefaults.standard.bool(forKey: "snapshotConversationSelect") {
            await testConversationSelection(store: store, tab: tab, window: window, save: save)
        }
        if let steps = UserDefaults.standard.string(forKey: "snapshotConversationEarlier") {
            await driveEarlier(steps, store: store, tab: tab, save: save)
        }
        if let script = UserDefaults.standard.string(forKey: "snapshotConversationDrive") {
            let passed = await driveConversation(script, store: store, tab: tab, rawLog: rawLog, save: save)
            if UserDefaults.standard.string(forKey: "snapshotConversationEarlier") != nil { await driveEarlier("turns", store: store, tab: tab, save: save) }
            ProcessAncestry.hangUpDescendants()
            exit(passed ? 0 : 1)
        }
        if UserDefaults.standard.bool(forKey: "snapshotLauncherFocus") {
            await probeLauncherFocus(store: store, window: window)
            save(".launcher.png")
            ProcessAncestry.hangUpDescendants()
            exit(0)
        }
        AppAction.showTerminal.perform(on: store)
        try? await Task.sleep(for: .seconds(1))
        surface("after Show Terminal")
        print("switch visibility: toolbar button \(store.canShowConversation), footer \(store.selectedStatusBarIsReachable)")
        save(".terminal.png")
        AppAction.showConversation.perform(on: store)
        try? await Task.sleep(for: .seconds(1))
        surface("after Show Conversation again")
        ProcessAncestry.hangUpDescendants()
        exit(0)
    }
}
#endif
