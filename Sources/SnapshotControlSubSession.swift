#if DEBUG
import AppKit
import BerthCore
import Darwin
import Foundation

extension Snapshot {
    private struct SubSessionResult {
        let status: Int32
        let output: String
        let seconds: Double
    }

    static func captureControlSubSession(store: Store, window: NSWindow, output: URL) async {
        let realHome = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) }
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], !home.isEmpty, home != realHome, !store.persistsTabs,
              UserDefaults.standard.bool(forKey: ControlService.enabledKey), Store.isEnabled(.codex), Store.isEnabled(.antigravity),
              let tool = ControlService.cliTool, let script = UserDefaults.standard.string(forKey: "snapshotControlSubSession"), script.hasPrefix("/")
        else { fail("FAIL: -snapshotControlSubSession <abs path to Fixtures/fake-agent.sh> needs a temporary CFFIXED_USER_HOME, -controlEnabled YES, -codexEnabled YES, -antigravityEnabled YES and the embedded berth-cli") }

        store.control.update()
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "sub-session-\(UUID().uuidString.prefix(8))")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        launchCommandOverride = "/bin/cat"
        let caller = store.openSession(.claude, cwd: folder.path, resuming: "control-fixture-caller", checkout: .main)
        launchCommandOverride = nil
        guard let caller else { fail("FAIL: could not open the fixture caller") }

        let environment = store.control.environment(for: caller)
        guard !environment.isEmpty else { fail("FAIL: could not start agent control. \(store.control.failure ?? "no environment")") }

        let scan = Task {
            while !Task.isCancelled {
                store.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        let berth = { (arguments: [String]) async -> SubSessionResult in
            let start = ContinuousClock.now
            let result = await runControlCLI(tool, arguments: arguments, environment: environment)
            return SubSessionResult(status: result.status, output: result.output, seconds: Double((ContinuousClock.now - start) / .milliseconds(1)) / 1000)
        }
        var failures = 0
        let check = { (name: String, passed: Bool, detail: String) in
            print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail)")")
            if !passed { failures += 1 }
        }

        for agent in Agent.allCases {
            let name = agent.rawValue
            launchCommandOverride = "/bin/sh '\(script)' \(name) '\(Store.claudeDirectory.path)' '\(Store.codexDirectory.path)' '\(Store.antigravityDirectory.path)' '\(folder.path)'"
            let opened = await berth(["open-session", "--agent", name, "--background", "--cwd", folder.path, "--", "Summarize alpha"])
            launchCommandOverride = nil
            let tab = opened.output
            guard opened.status == 0, let openedTab = store.tabs.first(where: { ControlService.shortID($0.id) == tab }) else {
                check("\(name) open-session in the background", false, "[\(opened.status)] \(opened.output)")
                continue
            }

            check("\(name) open-session in the background", store.selectedTabID == caller && store.parentClaims[openedTab.id] == nil, opened.output)

            let waited = await berth(["wait", tab, "--timeout", "90"])
            check("\(name) wait returns idle after the turn, not before it (\(waited.seconds) s)", waited.status == 0 && waited.output == "idle" && waited.seconds >= 1.5, "[\(waited.status)] \(waited.output)")

            let read = await berth(["read", tab])
            check("\(name) read prints the reply", read.status == 0 && read.output == "Fixture \(name) reply to: Summarize alpha", "[\(read.status)] \(read.output)")

            let sent = await berth(["send", tab, "Now beta"])
            let second = await berth(["wait", tab, "--timeout", "90"])
            let json = await berth(["read", tab, "--turns", "2", "--json"])
            let turns = (try? JSONDecoder().decode(ControlResponse.self, from: Data(json.output.utf8)))?.turns ?? []
            check("\(name) send, wait and read a follow-up", sent.status == 0 && second.output == "idle" && turns.map(\.reply) == ["Fixture \(name) reply to: Summarize alpha", "Fixture \(name) reply to: Now beta"], "send [\(sent.status)] \(sent.output), wait [\(second.status)] \(second.output), read \(json.output)")

            let listed = await berth(["ls", "--json"])
            let entry = (try? JSONDecoder().decode(ControlResponse.self, from: Data(listed.output.utf8)))?.tabs?.first { $0.id == tab }
            check("\(name) ls --json shows status, session id and agent", entry?.status == "idle" && entry?.session != nil && entry?.agent == name && entry?.openedByYou == true, listed.output)
            let independent = entry?.session.map { session in
                store.parentLinks[session] == nil && !store.pendingChildJoins.contains(session) && store.task(containing: session) == nil
            }
            check("\(name) claimed session has no parent or shared task", independent == true, listed.output)

            _ = await berth(["send", tab, "SLOW work"])
            let timedOut = await berth(["wait", tab, "--timeout", "1"])
            check("\(name) wait times out non-zero while the session works", timedOut.status != 0 && timedOut.output.contains("Timed out"), "[\(timedOut.status)] \(timedOut.output)")
            let finished = await berth(["wait", tab, "--timeout", "90"])
            check("\(name) wait sees the slow turn finish", finished.output == "idle", finished.output)

            if agent == .claude {
                _ = await berth(["send", tab, "ASK permission"])
                let waiting = await berth(["wait", tab, "--timeout", "90"])
                let question = await berth(["read", tab])
                let refused = await berth(["send", tab, "interrupt"])
                check("claude wait returns waiting with the reason", waiting.status == 0 && waiting.output.hasPrefix("waiting:permission prompt"), "[\(waiting.status)] \(waiting.output)")
                check("claude read shows the pending approval", question.output.contains("Approve Bash: ls"), question.output)
                check("claude send refuses while waiting", refused.status != 0 && refused.output.contains("waiting"), "[\(refused.status)] \(refused.output)")
                FileManager.default.createFile(atPath: folder.appending(path: "approve").path, contents: Data())
                try? await Task.sleep(for: .seconds(1))
                let resumed = await berth(["wait", tab, "--timeout", "90"])
                check("claude wait returns idle after the approval", resumed.output == "idle", resumed.output)
            }
            if agent == .antigravity, let image = image(of: window), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) { try? png.write(to: output) }

            let closed = await berth(["close", tab])
            check("\(name) close", closed.status == 0 && !store.tabs.contains { $0.id.uuidString.lowercased().hasPrefix(tab) }, "[\(closed.status)] \(closed.output)")
        }
        scan.cancel()
        print(failures == 0 ? "sub-session PASS" : "sub-session FAIL \(failures)")
        store.isTerminating = true
        ProcessAncestry.hangUpDescendants()
        exit(failures == 0 ? 0 : 1)
    }
}
#endif
