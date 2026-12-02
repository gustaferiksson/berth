@testable import BerthCore
import Foundation
import Testing

struct LiveSessionLoadTests {
    private func sessions(procStart: String?) throws -> [LiveSession] {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let start = procStart.map { #","procStart":"\#($0)""# } ?? ""
        let json = #"{"pid":\#(getpid()),"sessionId":"reused","cwd":"/","kind":"interactive"\#(start)}"#
        try Data(json.utf8).write(to: directory.appending(path: "\(getpid()).json"))
        return LiveSession.load(from: directory) { kill($0, 0) == 0 }
    }

    @Test func dropsSessionFileWhoseProcessIdWasReused() throws {
        #expect(try sessions(procStart: "Mon Jan  1 00:00:00 2001").isEmpty)
    }

    @Test func keepsSessionFileWhoseProcessStartMatches() throws {
        let listing = Process()
        listing.executableURL = URL(filePath: "/bin/ps")
        listing.arguments = ["-o", "lstart=", "-p", "\(getpid())"]
        listing.environment = ["TZ": "UTC"]
        let pipe = Pipe()
        listing.standardOutput = pipe
        try listing.run()
        let start = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(try sessions(procStart: start).count == 1)
    }

    @Test func readsProcessStartAsUTC() {
        #expect(LiveSession.parseProcStart("Wed Dec  2 08:47:45 2026")?.timeIntervalSince1970 == 1_796_201_265)
    }

    @Test func keepsSessionFileWithoutProcessStart() throws {
        #expect(try sessions(procStart: nil).count == 1)
    }
}
