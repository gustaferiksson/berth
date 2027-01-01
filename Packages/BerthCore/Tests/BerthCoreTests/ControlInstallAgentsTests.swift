@testable import BerthCore
import Foundation
import Testing

struct ControlInstallAgentsTests {
    @Test func codexGetsSessionStartOnlyInTheSettingsShape() throws {
        let fresh = try ControlInstall.settings(adding: Data(#"{"model":"x"}"#.utf8), agent: .codex)
        let root = try #require(JSONSerialization.jsonObject(with: fresh) as? [String: Any])
        let hooks = try #require(root["hooks"] as? [String: Any])

        #expect(hooks.keys.sorted() == ["SessionStart"])
        #expect(root["model"] as? String == "x")
        #expect(ControlInstall.hasHook(in: fresh, agent: .codex))
        #expect(!ControlInstall.hasHook(in: fresh, agent: .claude))
        #expect(try ControlInstall.settings(adding: fresh, agent: .codex) == fresh)
    }

    @Test func antigravityGetsANamedHookThatPrintsInjectedSteps() async throws {
        let existing = Data(#"{"other":{"Stop":[{"command":"true"}]}}"#.utf8)
        let merged = try ControlInstall.settings(adding: existing, agent: .antigravity)
        let root = try #require(JSONSerialization.jsonObject(with: merged) as? [String: Any])

        #expect(root["other"] != nil)
        #expect(ControlInstall.hasHook(in: merged, agent: .antigravity))
        #expect(try ControlInstall.settings(adding: merged, agent: .antigravity) == merged)

        let printed = try await Self.run(ControlInstall.antigravityHookCommand, tab: "tab-1")
        let output = try #require(JSONSerialization.jsonObject(with: Data(printed.utf8)) as? [String: Any])
        let steps = try #require(output["injectSteps"] as? [[String: Any]])
        let message = try #require((steps.first?["systemMessage"] as? [String: Any])?["systemMessage"] as? String)

        #expect(message.contains("tab tab-1"))
        #expect(try await Self.run(ControlInstall.antigravityHookCommand, tab: nil) == "{}")
    }

    @Test func antigravityRejectsANonObjectHooksFile() {
        #expect(throws: ControlInstall.SettingsError.self) { try ControlInstall.settings(adding: Data("[]".utf8), agent: .antigravity) }
    }

    @Test func refreshUpdatesAStaleAntigravityHook() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let hooksFile = directory.appending(path: "hooks.json")
        let stale = #"{"berth":{"SessionStart":[{"type":"command","command":"[ -z \"$BERTH_TAB_ID\" ] && printf '{}' || printf 'old'"}]}}"#
        try Data(stale.utf8).write(to: hooksFile)

        try ControlInstall.refreshInstalled(skillFile: directory.appending(path: "SKILL.md"), settingsFile: hooksFile, agent: .antigravity)

        #expect(try ControlInstall.hasHook(in: Data(contentsOf: hooksFile), agent: .antigravity))
    }

    private static func run(_ command: String, tab: String?) async throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", command]
        process.environment = tab.map { ["BERTH_TAB_ID": $0] } ?? [:]
        process.standardOutput = pipe
        let (exits, exited) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in exited.finish() }
        try process.run()
        for await _ in exits {}
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }
}
