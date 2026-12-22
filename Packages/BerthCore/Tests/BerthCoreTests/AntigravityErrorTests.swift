@testable import BerthCore
import Foundation
import SQLite3
import Testing

struct AntigravityErrorTests {
    private let id = "a1920000-0000-4000-8000-0000000000e1"
    private let quota = "Individual quota reached. Please upgrade your plan for higher limits. Resets in 7m0s."
    private let prompt = #"{"step_index":1,"type":"USER_INPUT","content":"<USER_REQUEST>Light the lantern</USER_REQUEST>"}"#
    private let reply = #"{"step_index":2,"type":"PLANNER_RESPONSE","content":"Lit.","tool_calls":[]}"#
    private let wakeUp = #"{"step_index":4,"type":"SYSTEM_MESSAGE","content":"The following is a <SYSTEM_MESSAGE> not actually sent by the user.\n\n<SYSTEM_MESSAGE>\n[Message] timestamp=2026-03-04T10:02:00Z sender=fixture/task-3 priority=MESSAGE_PRIORITY_HIGH content=Check the lantern\n</SYSTEM_MESSAGE>"}"#

    @Test func aTurnEndingInADatabaseOnlyErrorReadsIdleAndShowsTheError() throws {
        let fixture = try Fixture(id: id)
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let recent = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))
        let url = try fixture.writeTranscript([prompt, reply, wakeUp], modified: recent)
        let probe = LiveProbe(directory: fixture.root, tabs: [LiveProbe.Tab(sessionID: id, cwd: "/fixture", terminalTitle: "", opened: recent - 60, transcript: url)])
        #expect(Harness.antigravity.readLive(probe).first?.status == "busy")

        try fixture.writeDatabase([(3, 15, Data()), (4, 101, Data()), (5, 17, Self.errorPayload(quota))])
        #expect(!FileManager.default.fileExists(atPath: fixture.database.path + "-wal"))
        let live = try #require(Harness.antigravity.readLive(probe).first)
        #expect(live.status == "idle")
        #expect(live.activity == .idle)

        let chunk = try #require(AntigravityTranscript.read(url, after: nil, queue: []))
        let error = RemoteEntry(id: "step-5", kind: .reply, text: quota, isError: true)
        #expect(chunk.entries.last == error)
        let turns = Turn.turns(from: chunk.entries)
        guard case let .reply(last)? = turns.last?.parts.last else { Issue.record("no reply part"); return }

        #expect(last.isError && last.text == quota)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.database.deletingLastPathComponent().path) == [fixture.database.lastPathComponent])
    }

    @Test func aRetriedErrorKeepsTheTurnOpenAndStaysOutOfTheDatabaseRows() throws {
        let fixture = try Fixture(id: id)
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let recent = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))
        let retried = #"{"step_index":3,"type":"ERROR_MESSAGE","status":"DONE","error":"model output error: invalid tool call","content":"Error: model output error: invalid tool call"}"#
        let url = try fixture.writeTranscript([prompt, retried], modified: recent)
        try fixture.writeDatabase([(3, 17, Self.errorPayload("Retrying", retried: true))])
        let probe = LiveProbe(directory: fixture.root, tabs: [LiveProbe.Tab(sessionID: id, cwd: "/fixture", terminalTitle: "", opened: recent - 60, transcript: url)])
        #expect(Harness.antigravity.readLive(probe).first?.status == "busy")

        let entries = try #require(AntigravityTranscript.read(url, after: nil, queue: [])).entries
        #expect(entries.last == RemoteEntry(id: "step-3", kind: .reply, text: "model output error: invalid tool call", isError: true))
        #expect(entries.count(where: \.isError) == 1)
    }

    @Test func databaseErrorsMergeInStepOrderAndRepeatOnlyWhileTrailing() throws {
        let fixture = try Fixture(id: id)
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let url = try fixture.writeTranscript([prompt, reply, wakeUp])
        try fixture.writeDatabase([(0, 17, Self.errorPayload("Before the window")), (3, 17, Self.errorPayload(quota)), (5, 17, Data([0xFF]))])

        let full = try #require(AntigravityTranscript.read(url, after: nil, queue: []))
        #expect(full.entries.map(\.id) == ["step-1", "step-2", "step-3", "step-4", "step-5"])
        #expect(full.entries[2].text == quota)
        #expect(full.entries[4].text == AntigravityErrors.fallbackMessage)

        let unchanged = try #require(AntigravityTranscript.read(url, after: full.end, queue: []))
        #expect(unchanged.isContinuation)
        #expect(unchanged.entries.map(\.id) == ["step-5"])

        let next = #"{"step_index":6,"type":"USER_INPUT","content":"<USER_REQUEST>Again</USER_REQUEST>"}"#
        _ = try fixture.writeTranscript([prompt, reply, wakeUp, next])
        let continued = try #require(AntigravityTranscript.read(url, after: full.end, queue: []))
        #expect(continued.entries.map(\.id) == ["step-6"])
    }

    @Test func readsTheErrorThroughAnOpenWALDatabase() throws {
        let fixture = try Fixture(id: id)
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        _ = try fixture.writeTranscript([prompt])
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(fixture.database.path, &database) == SQLITE_OK)
        var persistWAL: Int32 = 1
        try #require(sqlite3_file_control(database, "main", SQLITE_FCNTL_PERSIST_WAL, &persistWAL) == SQLITE_OK)
        try #require(sqlite3_exec(database, "PRAGMA journal_mode=WAL; \(Fixture.schema)", nil, nil, nil) == SQLITE_OK)
        try Fixture.insert((2, 17, Self.errorPayload(quota)), into: database)
        #expect(FileManager.default.fileExists(atPath: fixture.database.path + "-wal"))
        #expect(AntigravityErrors.turnEndingFailure(in: fixture.database) == AntigravityErrors.Failure(index: 2, message: quota))
        #expect(AntigravityErrors.failures(in: fixture.database) == [AntigravityErrors.Failure(index: 2, message: quota)])
    }

    @Test func decodesThePrintedLineThenTheRawErrorAndSkipsUnknownFields() {
        let raw = Self.field(24, Self.field(3, Self.field(2, Data(" transport error ".utf8))))
        let withFixed = Data([0x09]) + Data(repeating: 0, count: 8) + Self.errorPayload(quota)
        #expect(AntigravityErrors.failure(index: 1, payload: raw)?.message == "transport error")
        #expect(AntigravityErrors.failure(index: 1, payload: withFixed)?.message == quota)
        #expect(AntigravityErrors.failure(index: 1, payload: Self.errorPayload("Retrying", retried: true)) == nil)
        #expect(AntigravityErrors.failure(index: 1, payload: Data())?.message == AntigravityErrors.fallbackMessage)
        #expect(AntigravityErrors.database(forTranscript: URL(filePath: "/x/brain/not-a-uuid/.system_generated/logs/transcript_full.jsonl")) == nil)
    }

    static func errorPayload(_ message: String, retried: Bool = false) -> Data {
        let details = field(3, field(1, Data(message.utf8)) + field(2, Data("transport error (ResourceExhausted, HTTP 429)".utf8)) + varintField(7, 429))
        return varintField(1, 17) + varintField(4, 3) + field(24, details + (retried ? varintField(4, 1) : varintField(5, 1)))
    }

    private static func varint(_ value: UInt64) -> Data {
        var rest = value
        var data = Data()
        repeat {
            let low = UInt8(rest & 0x7F)
            rest >>= 7
            data.append(rest == 0 ? low : low | 0x80)
        } while rest != 0
        return data
    }

    private static func field(_ number: UInt64, _ bytes: Data) -> Data {
        varint(number << 3 | 2) + varint(UInt64(bytes.count)) + bytes
    }

    private static func varintField(_ number: UInt64, _ value: UInt64) -> Data {
        varint(number << 3) + varint(value)
    }

    private struct Fixture {
        static let schema = "CREATE TABLE steps(idx integer PRIMARY KEY, step_type integer NOT NULL DEFAULT 0, status integer NOT NULL DEFAULT 0, step_payload blob);"

        let id: String
        let root = FileManager.default.temporaryDirectory.appending(path: "agy-errors-\(UUID().uuidString)")
        var database: URL { root.appending(path: "conversations/\(id).db") }

        init(id: String) throws {
            self.id = id
            try FileManager.default.createDirectory(at: root.appending(path: "conversations"), withIntermediateDirectories: true)
        }

        func writeTranscript(_ lines: [String], modified: Date = .now) throws -> URL {
            let logs = root.appending(path: "brain/\(id)/.system_generated/logs")
            try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
            let url = logs.appending(path: "transcript_full.jsonl")
            try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
            return url
        }

        func writeDatabase(_ steps: [(index: Int, type: Int, payload: Data)]) throws {
            var connection: OpaquePointer?
            defer { sqlite3_close(connection) }
            try #require(sqlite3_open(database.path, &connection) == SQLITE_OK)
            try #require(sqlite3_exec(connection, Self.schema, nil, nil, nil) == SQLITE_OK)
            for step in steps {
                try Self.insert(step, into: connection)
            }
        }

        static func insert(_ step: (index: Int, type: Int, payload: Data), into connection: OpaquePointer?) throws {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            try #require(sqlite3_prepare_v2(connection, "INSERT INTO steps (idx, step_type, status, step_payload) VALUES (?, ?, 3, ?)", -1, &statement, nil) == SQLITE_OK)
            sqlite3_bind_int64(statement, 1, Int64(step.index))
            sqlite3_bind_int64(statement, 2, Int64(step.type))
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            _ = step.payload.withUnsafeBytes { sqlite3_bind_blob(statement, 3, $0.baseAddress, Int32($0.count), transient) }
            try #require(sqlite3_step(statement) == SQLITE_DONE)
        }
    }
}
