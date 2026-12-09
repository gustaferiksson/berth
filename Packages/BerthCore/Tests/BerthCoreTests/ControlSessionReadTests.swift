@testable import BerthCore
import Foundation
import Testing

struct ControlSessionReadTests {
    private let environment = ControlEnvironment.variables(socketPath: "/tmp/control.sock", token: "tok", tab: "me")

    @Test func readParsesItsOptions() throws {
        let last = try ControlCommand.parse(["read", "ab12", "--last", "--json"], environment: environment, currentDirectory: "/")
        let turns = try ControlCommand.parse(["read", "ab12", "--turns", "3"], environment: environment, currentDirectory: "/")
        let plain = try ControlCommand.parse(["read", "ab12"], environment: environment, currentDirectory: "/")
        #expect(last.request.operation == .read && last.request.tab == "ab12" && last.request.turns == 1 && last.json)
        #expect(turns.request.turns == 3)
        #expect(plain.request.turns == nil)
        #expect(throws: ControlCommand.UsageError.self) { try ControlCommand.parse(["read", "ab12", "--turns", "0"], environment: environment, currentDirectory: "/") }
        #expect(throws: ControlCommand.UsageError.self) { try ControlCommand.parse(["read", "ab12", "--last", "--turns", "2"], environment: environment, currentDirectory: "/") }
    }

    @Test func liveStatusMapsToTheWaitVocabulary() throws {
        let decode = { (json: String) throws -> LiveSession in try JSONDecoder().decode(LiveSession.self, from: Data(json.utf8)) }
        #expect(try decode(#"{"pid":1,"sessionId":"a","cwd":"/","status":"busy"}"#).controlState == "working")
        #expect(try decode(#"{"pid":1,"sessionId":"a","cwd":"/","status":"idle"}"#).controlState == "idle")
        #expect(try decode(#"{"pid":1,"sessionId":"a","cwd":"/","status":"waiting","waitingFor":"permission prompt"}"#).controlState == "waiting:permission prompt")
    }

    @Test func lastTurnsCarryTheirReplies() {
        let entries = [
            RemoteEntry(id: "1", kind: .prompt, text: "first"),
            RemoteEntry(id: "2", kind: .reply, text: "one"),
            RemoteEntry(id: "3", kind: .prompt, text: "second"),
            RemoteEntry(id: "4", kind: .reply, text: "two"),
            RemoteEntry(id: "5", kind: .reply, text: "three"),
        ]
        let last = ControlSessionRead.turns(from: entries, last: 1)
        #expect(last == [ControlTurn(prompt: "second", reply: "two\n\nthree")])
        #expect(ControlSessionRead.text(of: last, pending: nil, state: "idle") == "two\n\nthree")
        #expect(ControlSessionRead.text(of: last, pending: "Approve Bash: ls", state: "waiting:permission prompt").hasSuffix("[waiting:permission prompt] Approve Bash: ls"))
        #expect(ControlSessionRead.turns(from: entries, last: 5).count == 2)
    }
}
