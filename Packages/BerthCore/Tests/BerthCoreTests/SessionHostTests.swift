@testable import BerthCore
import Darwin
import Foundation
import Testing

struct SessionHostTests {
    @Test func framesSurviveSplitReads() throws {
        let frames: [HostFrame] = [.attach(cols: 120, rows: 40), .join(cols: 90, rows: 20), .input([1, 2, 3]), .resize(cols: 80, rows: 24), .hangUp, .probe, .output(Array(repeating: 7, count: 70_000)), .exit(-9), .replaced, .hello(host: 1234, child: 5678), .watch(cols: 120, rows: 40), .key(HostKey(code: 40, modifiers: 2, unshifted: 117, text: "u")), .paste("two\nlines"), .screen(title: "", lines: ["first", "", "third"])]
        let stream = frames.flatMap { $0.encoded() }
        var decoder = HostFrameDecoder()
        var decoded: [HostFrame] = []
        for start in stride(from: 0, to: stream.count, by: 7) {
            decoded += try decoder.decode(Array(stream[start..<min(start + 7, stream.count)]))
        }

        #expect(decoded == frames)
    }

    @Test func decoderRejectsOversizedAndUnknownFrames() {
        var decoder = HostFrameDecoder()
        #expect(throws: SessionHostError.malformedFrame) { try decoder.decode([0x81, 0xFF, 0xFF, 0xFF, 0xFF]) }

        var other = HostFrameDecoder()
        #expect(throws: SessionHostError.malformedFrame) { try other.decode([0x42, 0, 0, 0, 0]) }

        var old = HostFrameDecoder()
        #expect(throws: SessionHostError.unsupportedVersion(9)) { try old.decode([0x01, 0, 0, 0, 5, 9, 0, 80, 0, 24]) }
    }

    @Test func ringKeepsTheNewestBytes() {
        var ring = ScrollbackRing(capacity: 10)
        ring.append(Self.bytes(0..<8))
        #expect(ring.contents == Self.bytes(0..<8))

        ring.append(Self.bytes(8..<15))
        #expect(ring.contents == Self.bytes(5..<15))

        for start in stride(from: 15, to: 100, by: 5) { ring.append(Self.bytes(start..<(start + 5))) }
        #expect(ring.contents == Self.bytes(90..<100))
    }

    @Test func replayDropsQueriesTheShellWouldReceiveAnswersTo() {
        let queries = ["\u{1B}[6n", "\u{1B}[?6n", "\u{1B}[c", "\u{1B}[>0q", "\u{1B}[16t", "\u{1B}[18t", "\u{1B}[?2026$p", "\u{1B}[?u", "\u{1B}]11;?\u{07}", "\u{1B}]10;?\u{1B}\\", "\u{1B}]4;1;?\u{07}", "\u{1B}P$qm\u{1B}\\"]
        for query in queries {
            #expect(ReplayQueries.removed(from: Array(("a" + query + "b").utf8)) == Array("ab".utf8), "\(query.debugDescription)")
        }

        let kept = "\u{1B}[31mred\u{1B}[0m\u{1B}[2J\u{1B}[10;5H\u{1B}[?25l\u{1B}[8;24;80t\u{1B}]0;title\u{07}\u{1B}]11;rgb:00/00/00\u{07}\u{1B}]8;;https://x.y\u{1B}\\link\u{1B}[?1049h\u{1B}[>1u"
        #expect(ReplayQueries.removed(from: Array(kept.utf8)) == Array(kept.utf8))

        var unfinished: [UInt8] = []
        let reads = ["a\u{1B}", "[6", "nb\u{1B}]11;", "?\u{07}c\u{1B}[3", "1md"].flatMap { ReplayQueries.removed(from: Array($0.utf8), carrying: &unfinished) }
        #expect(reads == Array("abc\u{1B}[31md".utf8))
    }

    @Test func socketPathsUseAShortStableName() throws {
        let id = "8D0F2A52-1C4B-4E0B-9C4A-3B3F0A3A9D11"
        #expect(try SessionHost.socketPath(directory: "/tmp/h", id: id) == "/tmp/h/8d0f2a521c4b.sock")
        #expect(throws: SessionHostError.pathTooLong) { try SessionHost.socketPath(directory: "/tmp/" + String(repeating: "x", count: 120), id: id) }
    }

    @Test func hostOutlivesItsClientReplaysScrollbackAndEndsOnHangUp() async throws {
        let directory = try Self.shortDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }

        let id = UUID().uuidString
        try await Self.start(directory: directory, id: id, command: "echo first-marker; exec cat")
        let path = try SessionHost.socketPath(directory: directory, id: id)
        let identity = try #require(SessionHost.probe(socketPath: path))

        let first = try HostConnection(socketPath: path)
        first.send(.attach(cols: 80, rows: 24))
        #expect(try Self.read(first, until: "first-marker").contains("first-marker"))

        first.send(.input(Array("typed-line\n".utf8)))
        #expect(try Self.read(first, until: "typed-line").contains("typed-line"))

        let second = try HostConnection(socketPath: path)
        second.send(.attach(cols: 100, rows: 30))
        let replay = try Self.read(second, until: "typed-line")
        #expect(replay.contains("first-marker") && replay.contains("typed-line"))
        #expect(try Self.frames(first).contains(.replaced))

        #expect(SessionHost.probe(socketPath: path)?.child == identity.child)
        #expect(kill(identity.child, 0) == 0)

        SessionHost.hangUp(socketPath: path)
        #expect(Self.eventually { kill(identity.child, 0) != 0 && kill(identity.host, 0) != 0 })
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test func hostRecordsTheBuildThatStartedItUntilItEnds() async throws {
        let directory = try Self.shortDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }

        let id = UUID().uuidString
        try await Self.start(directory: directory, id: id, command: "exec cat", build: "older-build")
        let path = try SessionHost.socketPath(directory: directory, id: id)
        #expect(SessionHost.build(socketPath: path) == "older-build")

        try await Self.start(directory: directory, id: id, command: "exec cat", build: "newer-build")
        #expect(SessionHost.build(socketPath: path) == "older-build")

        SessionHost.hangUp(socketPath: path)
        #expect(Self.eventually { SessionHost.build(socketPath: path) == nil })

        try await Self.start(directory: directory, id: id, command: "exec cat")
        #expect(SessionHost.build(socketPath: path) == nil)
        SessionHost.hangUp(socketPath: path)
    }

    @Test func dumpReadsScrollbackWithoutReplacingTheAttachedClient() async throws {
        let directory = try Self.shortDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }

        let id = UUID().uuidString
        try await Self.start(directory: directory, id: id, command: "echo dump-marker; exec cat")
        let path = try SessionHost.socketPath(directory: directory, id: id)
        let attached = try HostConnection(socketPath: path)
        attached.send(.attach(cols: 80, rows: 24))
        #expect(try Self.read(attached, until: "dump-marker").contains("dump-marker"))

        let dumped = try #require(SessionHost.dump(socketPath: path))
        #expect(String(decoding: dumped, as: UTF8.self).contains("dump-marker"))
        #expect(try !Self.frames(attached).contains(.replaced))

        SessionHost.hangUp(socketPath: path)
    }

    @Test func aGuestSharesTheTerminalAndTheOneTypedInLastDecidesTheSize() async throws {
        let directory = try Self.shortDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }

        let id = UUID().uuidString
        try await Self.start(directory: directory, id: id, command: "stty -echo; echo ready; while read line; do echo \"$line $(stty size)\"; done")
        let path = try SessionHost.socketPath(directory: directory, id: id)
        let own = try HostConnection(socketPath: path)
        own.send(.attach(cols: 80, rows: 24))
        #expect(try Self.read(own, until: "ready").contains("ready"))

        try {
            let guest = try HostConnection(socketPath: path)
            guest.send(.join(cols: 132, rows: 50))
            #expect(try Self.read(guest, until: "ready").contains("ready"))

            guest.send(.input(Array("from-guest\n".utf8)))
            #expect(try Self.read(guest, until: "from-guest 50 132").contains("from-guest 50 132"))
            #expect(try Self.read(own, until: "from-guest 50 132").contains("from-guest 50 132"))

            own.send(.input(Array("at-home\n".utf8)))
            #expect(try Self.read(guest, until: "at-home 24 80").contains("at-home 24 80"))

            guest.send(.input(Array("\u{1B}[I".utf8)))
            guest.send(.input(Array("away\n".utf8)))
            #expect(try Self.read(own, until: "away 50 132").contains("away 50 132"))
        }()

        let revertsToOwnSize = Self.eventually {
            own.send(.input(Array("from-own\n".utf8)))
            return (try? Self.frames(own).contains { if case let .output(bytes) = $0 { String(decoding: bytes, as: UTF8.self).contains("from-own 24 80") } else { false } }) == true
        }
        #expect(revertsToOwnSize)
        SessionHost.hangUp(socketPath: path)
    }

    @Test func aWatcherReadsTheScreenAndTypesTheWayTheProgramAskedFor() async throws {
        let directory = try Self.shortDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }

        let id = UUID().uuidString
        // Asks for the cursor position before anyone watches, then shows what it receives.
        try await Self.start(directory: directory, id: id, command: #"stty raw -echo; printf '\033]0;a title\007first\033[31m red\033[0m\r\n\033[6n\033[>1u\033[?2004h'; exec cat -v"#)
        let watcher = try HostConnection(socketPath: SessionHost.socketPath(directory: directory, id: id))
        watcher.send(.watch(cols: 100, rows: 30))
        let started = try Self.screen(watcher) { $0.contains("^[[2;1R") }
        #expect(started?.title == "a title")
        #expect(started?.lines.first == "first red")

        watcher.send(.key(HostKey(code: 58, modifiers: 0, unshifted: 0, text: "")))
        watcher.send(.key(HostKey(code: 40, modifiers: 2, unshifted: 117, text: "u")))
        watcher.send(.paste("two\nlines"))
        let typed = try Self.screen(watcher) { $0.contains("[201~") }
        #expect(typed?.lines.joined().contains("^M^[[117;5u^[[200~two") == true)

        try SessionHost.hangUp(socketPath: SessionHost.socketPath(directory: directory, id: id))
        #expect(try Self.eventually { try Self.frames(watcher).contains { if case .exit = $0 { true } else { false } } })
    }

    @Test func modesOutliveTheirSequencesInTheScrollback() {
        var modes = TerminalModes()
        for chunk in ["\u{1B}[?2004h\u{1B}[?25l text \u{1B}[?10", "49h\u{1B}[>1u\u{1B}[?2026h", "\u{1B}[31mred\u{1B}", "[?1004;1006h"] { modes.read(Array(chunk.utf8)) }
        #expect(String(decoding: modes.restoring, as: UTF8.self) == "\u{1B}[?1049h\u{1B}[?25l\u{1B}[?1004h\u{1B}[?1006h\u{1B}[?2004h\u{1B}[=1;1u")

        modes.read(Array("\u{1B}[<u\u{1B}[?1049l".utf8))
        #expect(String(decoding: modes.restoring, as: UTF8.self) == "\u{1B}[?1049l\u{1B}[?25l\u{1B}[?1004h\u{1B}[?1006h\u{1B}[?2004h")

        modes.read(Array("\u{1B}c".utf8))
        #expect(modes.restoring.isEmpty)
    }

    @Test func clientsReceiveTheChildsExitStatus() async throws {
        let directory = try Self.shortDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }

        let id = UUID().uuidString
        try await Self.start(directory: directory, id: id, command: "read line; exit 3")
        let connection = try HostConnection(socketPath: SessionHost.socketPath(directory: directory, id: id))
        connection.send(.attach(cols: 80, rows: 24))
        connection.send(.input(Array("\n".utf8)))

        var status: Int32?
        let deadline = Date.now.addingTimeInterval(10)
        while status == nil, Date.now < deadline {
            guard let frames = try connection.receive(timeout: 0.2) else { break }

            for case let .exit(code) in frames { status = code }
        }

        #expect(status == 3)
    }

    private static func bytes(_ range: Range<Int>) -> [UInt8] {
        range.map { UInt8($0) }
    }

    private static func shortDirectory() throws -> String {
        let directory = "/tmp/bh-" + UUID().uuidString.prefix(8)
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func start(directory: String, id: String, command: String, build: String? = nil) async throws {
        let package = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let tool = try #require(["out/Products/Debug", "debug"].map { package.appending(path: ".build/\($0)/berth-host") }.first { FileManager.default.isExecutableFile(atPath: $0.path) })
        let process = Process()
        process.executableURL = tool
        process.arguments = ["start", directory, id, command] + (build.map { [$0] } ?? [])
        let (exits, exited) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in exited.finish() }
        try process.run()
        for await _ in exits {}
        try #require(process.terminationStatus == 0)
    }

    private static func frames(_ connection: HostConnection) throws -> [HostFrame] {
        try connection.receive(timeout: 1) ?? []
    }

    private static func read(_ connection: HostConnection, until needle: String) throws -> String {
        var text = ""
        let deadline = Date.now.addingTimeInterval(10)
        while !text.contains(needle), Date.now < deadline {
            guard let frames = try connection.receive(timeout: 0.2) else { break }

            for case let .output(bytes) in frames { text += String(decoding: bytes, as: UTF8.self) }
        }
        return text
    }

    private static func screen(_ connection: HostConnection, until isShown: (String) -> Bool) throws -> (title: String, lines: [String])? {
        var latest: (title: String, lines: [String])?
        let deadline = Date.now.addingTimeInterval(10)
        while latest.map({ isShown($0.lines.joined(separator: "\n")) }) != true, Date.now < deadline {
            guard let frames = try connection.receive(timeout: 0.2) else { break }

            for case let .screen(title, lines) in frames { latest = (title, lines) }
        }
        return latest
    }

    private static func eventually(_ condition: () throws -> Bool) rethrows -> Bool {
        for _ in 0..<100 {
            if try condition() { return true }

            poll(nil, 0, 50)
        }
        return false
    }
}
