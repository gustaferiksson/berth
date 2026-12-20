@testable import BerthCore
import Foundation
import Testing

struct CompactionTrackerTests {
    private static let prompt = #"{"type":"user","message":{"role":"user","content":"tidy the tide tables"}}"#
    private static let reply = #"{"type":"assistant","message":{"role":"assistant","content":[]}}"#
    private static let command = #"{"type":"user","message":{"role":"user","content":"<command-name>/compact</command-name>"}}"#
    private static let boundary = #"{"type":"system","subtype":"compact_boundary","content":"Conversation compacted"}"#

    private func transcript(_ lines: [String]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "compaction-\(UUID().uuidString).jsonl")
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        return url
    }

    private func append(_ line: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }

        try handle.seekToEnd()
        try handle.write(contentsOf: Data((line + "\n").utf8))
    }

    private func live(_ status: String) -> [String: LiveSession] {
        ["s1": LiveSession(pid: 1, sessionId: "s1", cwd: "/work/tidewater", status: status)]
    }

    @Test func hookMarksABusySessionUntilTheBoundaryLands() throws {
        let url = try transcript([Self.prompt, Self.reply])
        defer { try? FileManager.default.removeItem(at: url) }

        var tracker = CompactionTracker()
        #expect(tracker.marking(live("busy")) { _ in url }["s1"]?.isCompacting == false)

        tracker.started(session: "s1", transcript: url)
        #expect(tracker.marking(live("busy")) { _ in url }["s1"]?.isCompacting == true)
        #expect(tracker.marking(live("busy")) { _ in url }["s1"]?.activity == .working)

        try append(Self.boundary, to: url)
        #expect(tracker.marking(live("busy")) { _ in url }["s1"]?.isCompacting == false)
        #expect(tracker.marking(live("busy")) { _ in url }["s1"]?.isCompacting == false)
    }

    @Test func aReplyWithoutABoundaryClearsAStuckHookMark() throws {
        let url = try transcript([Self.prompt, Self.reply])
        defer { try? FileManager.default.removeItem(at: url) }

        var tracker = CompactionTracker()
        tracker.started(session: "s1", transcript: url)
        #expect(tracker.marking(live("busy")) { _ in url }["s1"]?.isCompacting == true)

        try append(Self.reply, to: url)
        #expect(tracker.marking(live("busy")) { _ in url }["s1"]?.isCompacting == false)
        #expect(tracker.marking(live("busy")) { _ in url }["s1"]?.isCompacting == false)
    }

    @Test func aBoundaryFromBeforeTheHookDoesNotEndTheCompaction() throws {
        let url = try transcript([Self.boundary, Self.prompt, Self.reply])
        defer { try? FileManager.default.removeItem(at: url) }

        var tracker = CompactionTracker()
        tracker.started(session: "s1", transcript: url)

        #expect(tracker.marking(live("busy")) { _ in url }["s1"]?.isCompacting == true)
    }

    @Test func leavingBusyClearsTheMarkForGood() throws {
        let url = try transcript([Self.prompt])
        defer { try? FileManager.default.removeItem(at: url) }

        var tracker = CompactionTracker()
        tracker.started(session: "s1", transcript: url)

        #expect(tracker.marking(live("idle")) { _ in url }["s1"]?.isCompacting == false)
        #expect(tracker.marking(live("busy")) { _ in url }["s1"]?.isCompacting == false)
    }

    @Test func typedCompactCommandMarksWithoutTheHook() throws {
        let url = try transcript([Self.prompt, Self.reply, Self.command])
        defer { try? FileManager.default.removeItem(at: url) }

        var tracker = CompactionTracker()
        #expect(tracker.marking(live("busy")) { _ in url }["s1"]?.isCompacting == true)
        #expect(tracker.marking(live("idle")) { _ in url }["s1"]?.isCompacting == false)

        try append(Self.boundary, to: url)
        #expect(tracker.marking(live("busy")) { _ in url }["s1"]?.isCompacting == false)
    }

    @Test func anOldCompactCommandFollowedByAReplyDoesNotMark() throws {
        let url = try transcript([Self.command, Self.reply])
        defer { try? FileManager.default.removeItem(at: url) }

        var tracker = CompactionTracker()
        #expect(tracker.marking(live("busy")) { _ in url }["s1"]?.isCompacting == false)
    }

    @Test func compactHookCommandParsesToACompactingRequestAndIsAlwaysSuccessful() throws {
        let environment = [ControlEnvironment.socket: "/tmp/s", ControlEnvironment.token: "tok", ControlEnvironment.tab: "me"]
        let invocation = try ControlCommand.parse(["compacting"], environment: environment, currentDirectory: "/work")

        #expect(invocation.request == ControlRequest(token: "tok", caller: "me", operation: .compacting))
        #expect(throws: ControlCommand.UsageError.self) { try ControlCommand.parse(["compacting", "extra"], environment: environment, currentDirectory: "/work") }
        #expect(ControlInstall.compactHookCommand.hasPrefix(#"[ -z "$BERTH_TAB_ID" ] ||"#))
        #expect(ControlInstall.compactHookCommand.hasSuffix("; true"))
    }

    private func runCompactHook(payload: String, tab: String?) async throws -> Bool {
        let directory = FileManager.default.temporaryDirectory.appending(path: "compact-hook-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let marker = directory.appending(path: "called")
        let fake = directory.appending(path: "berth")
        try Data("#!/bin/sh\ntouch '\(marker.path)'\n".utf8).write(to: fake)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)

        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", ControlInstall.compactHookCommand]
        process.environment = ["PATH": "\(directory.path):/usr/bin:/bin"].merging(tab.map { ["BERTH_TAB_ID": $0] } ?? [:]) { $1 }
        let input = Pipe()
        process.standardInput = input
        let (exits, exited) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in exited.finish() }
        try process.run()
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try? input.fileHandleForWriting.write(contentsOf: Data(payload.utf8))
        try input.fileHandleForWriting.close()
        for await _ in exits {}

        #expect(process.terminationStatus == 0)
        return FileManager.default.fileExists(atPath: marker.path)
    }

    @Test func compactHookMarksAMainCompactionButNotASubagentsOrAnUntrackedShells() async throws {
        let main = #"{"session_id":"s1","transcript_path":"/p/s1.jsonl","cwd":"/work","hook_event_name":"PreCompact","trigger":"auto","custom_instructions":""}"#
        let subagent = #"{"session_id":"s1","transcript_path":"/p/s1.jsonl","cwd":"/work","hook_event_name":"PreCompact","trigger":"auto","agent_id":"a1b2c3","agent_type":"general-purpose"}"#
        let mainWithAgentFlag = #"{"session_id":"s1","hook_event_name":"PreCompact","trigger":"manual","agent_type":"reviewer"}"#

        #expect(try await runCompactHook(payload: main, tab: "me"))
        #expect(try await runCompactHook(payload: mainWithAgentFlag, tab: "me"))
        #expect(try await !runCompactHook(payload: subagent, tab: "me"))
        #expect(try await !runCompactHook(payload: main, tab: nil))
    }

    @Test func installAddsBothHooksAndRefreshAddsPreCompactBesideAnInstalledSessionStart() throws {
        let fresh = try ControlInstall.settings(adding: nil)
        let hooks = try #require(try (JSONSerialization.jsonObject(with: fresh) as? [String: Any])?["hooks"] as? [String: Any])
        #expect(Set(hooks.keys) == ["SessionStart", "PreCompact"])
        #expect(ControlInstall.hasHook(in: fresh))
        #expect(try ControlInstall.settings(adding: fresh) == fresh)

        let directory = FileManager.default.temporaryDirectory.appending(path: "compaction-hooks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let settingsFile = directory.appending(path: "settings.json")
        let earlier = #"{"hooks":{"PreCompact":[{"hooks":[{"type":"command","command":"echo mine"}]}],"SessionStart":[{"hooks":[{"type":"command","command":"\#(ControlInstall.hookCommand.replacing("\"", with: "\\\""))"}]}]}}"#
        try Data(earlier.utf8).write(to: settingsFile)
        #expect(try !ControlInstall.hasHook(in: Data(contentsOf: settingsFile)))

        try ControlInstall.refreshInstalled(skillFile: directory.appending(path: "SKILL.md"), settingsFile: settingsFile)

        let refreshed = try Data(contentsOf: settingsFile)
        #expect(ControlInstall.hasHook(in: refreshed))
        #expect(String(decoding: refreshed, as: UTF8.self).contains("echo mine"))

        let stale = #"[ -z "$BERTH_TAB_ID" ] || berth compacting >/dev/null 2>&1; true"#
        let older = #"{"hooks":{"PreCompact":[{"hooks":[{"type":"command","command":"\#(stale.replacing("\"", with: "\\\""))"}]}],"SessionStart":[{"hooks":[{"type":"command","command":"\#(ControlInstall.hookCommand.replacing("\"", with: "\\\""))"}]}]}}"#
        try Data(older.utf8).write(to: settingsFile)
        try ControlInstall.refreshInstalled(skillFile: directory.appending(path: "SKILL.md"), settingsFile: settingsFile)

        let upgraded = try #require(try (JSONSerialization.jsonObject(with: Data(contentsOf: settingsFile)) as? [String: Any])?["hooks"] as? [String: Any])
        let groups = try #require(upgraded["PreCompact"] as? [[String: Any]])
        #expect(groups.count == 1)
        #expect((groups[0]["hooks"] as? [[String: Any]])?.first?["command"] as? String == ControlInstall.compactHookCommand)
    }

    @Test func compactingFlagTravelsOnlyWhereOlderAppsIgnoreIt() throws {
        let session = RemoteSession(id: "s1", title: "Tide tables", folder: "/work/tidewater", branch: nil, lastActivity: Date(timeIntervalSince1970: 0), status: "busy", waitingFor: nil, waitingSince: nil, isOpen: true, isLocked: false, isCompacting: true)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(session)) as? [String: Any])
        #expect(object["isCompacting"] as? Bool == true)

        object["isCompacting"] = nil
        #expect(try JSONDecoder().decode(RemoteSession.self, from: JSONSerialization.data(withJSONObject: object)).isCompacting == nil)

        var tracker = LiveActivityTracker()
        let sources = [LiveActivityState.Source(id: "s1", title: "Tide tables", folder: "/work/tidewater", status: "busy", waitingFor: nil, isCompacting: true)]
        let row = try #require(tracker.state(from: sources, now: .now)?.rows.first)
        #expect(row.phase == .working && row.isCompacting == true)

        let status = Data(#"{"pid":1,"sessionId":"s1","cwd":"/w","status":"busy","isCompacting":true}"#.utf8)
        #expect(try JSONDecoder().decode(LiveSession.self, from: status).isCompacting == false)
    }
}
