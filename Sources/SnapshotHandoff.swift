#if DEBUG
import AppKit
import BerthCore
import Foundation

extension Snapshot {
    nonisolated(unsafe) static var launchCommandOverride: String?
    nonisolated(unsafe) static var launchedCommands: [String] = []

    static func driveHandoff(_ mode: String, store: Store, tab: Tab, save: (String) -> Void) async {
        let requested = UserDefaults.standard.string(forKey: "snapshotHandoffTarget").flatMap(Agent.init(rawValue:))
        guard let target = requested ?? Agent.allCases.first(where: { $0 != tab.agent }), let model = store.conversationModels[tab.id] else { exit(1) }

        let parts = mode.split(separator: ":", maxSplits: 1).map(String.init)
        print("handoff targets \(store.handoffTargets(from: tab).map(\.name)), chip items \(store.handoffTargets(from: tab).map { "Continue in \($0.name)" })")
        print("handoff palette \(AppAction.handoffActions.filter { $0.isAvailable(in: store) }.map(\.title))")
        if parts[0] == "pending" {
            store.beginHandoff(from: tab.id, to: target)
            await store.loadLaunchModels(target)
            if parts.count == 2 { store.handoffLaunch[tab.id]?.model = parts[1] }
            print("handoff launch \(target.name) \(store.handoffLaunch[tab.id].map { "model \($0.model.isEmpty ? "default" : $0.model), effort \($0.effort.isEmpty ? "default" : $0.effort)" } ?? "none")")
            try? await Task.sleep(for: .seconds(1))
            print("handoff pending \(store.pendingHandoffs[tab.id]?.name ?? "none")")
            save(".handoff-pending.png")
        } else if parts[0] == "divider", let sessionID = tab.sessionID {
            store.handoffLinks[sessionID] = HandoffLink(source: target, sessionID: "handoff-source-fixture")
            try? await Task.sleep(for: .seconds(1))
            print("handoff link \(store.handoffLinks[sessionID].map { "\($0.source.name) \($0.sessionID)" } ?? "none")")
            save(".handoff-divider.png")
        } else if parts[0] == "warn", parts.count == 2 {
            store.beginHandoff(from: tab.id, to: target)
            try? await Task.sleep(for: .seconds(2))
            let now = Date.now.timeIntervalSince1970 * 1000
            store.fakeLiveSessions = [LiveSession(pid: 0, sessionId: tab.sessionID ?? "", cwd: tab.cwd, kind: "tab", status: "idle", statusUpdatedAt: now, startedAt: now, observesWaiting: true)]
            model.setText(parts[1])
            await model.send()
            try? await Task.sleep(for: .seconds(1))
            print("handoff warning \(model.handoffWarning ?? "none"), tabs \(store.tabs.count)")
            save(".handoff-warning.png")
        } else if parts[0] == "send" || parts[0] == "sendWithoutPending", parts.count == 2 {
            await sendHandoff(parts[1], pending: parts[0] == "send", target: target, store: store, tab: tab, model: model, save: save)
        }
        ProcessAncestry.hangUpDescendants()
        exit(0)
    }

    private static func sendHandoff(_ message: String, pending: Bool, target: Agent, store: Store, tab: Tab, model: ConversationModel, save: (String) -> Void) async {
        let log = "/tmp/berth-handoff-\(ProcessInfo.processInfo.processIdentifier).log"
        try? FileManager.default.removeItem(atPath: log)
        launchCommandOverride = "/bin/zsh -c 'printf \"\\033]0;Ready\\007\"; stty raw -echo; printf \"\\033[?2004h\"; exec cat >> \"\(log)\"'"
        if pending {
            store.beginHandoff(from: tab.id, to: target)
            if let slug = UserDefaults.standard.string(forKey: "snapshotHandoffModel") { store.handoffLaunch[tab.id]?.model = slug }
        }
        let tabsBefore = store.tabs.count
        model.setText(message)
        await model.send()
        print("handoff launch command \(launchedCommands.last ?? "none")")
        print("handoff send notice \(model.notice ?? "none"), tabs \(tabsBefore) to \(store.tabs.count), selected agent \(store.tabs.first { $0.id == store.selectedTabID }?.agent.name ?? "none")")
        if pending, let source = tab.sessionID {
            guard store.tabs.count == tabsBefore + 1, let opened = store.tabs.last, store.selectedTabID == opened.id, opened.agent == target else {
                fail("FAIL in-app handoff did not select the target tab")
            }

            let linked = if let session = opened.sessionID {
                store.handoffLinks[session]?.sessionID == source && store.parentLinks[session] == source
            } else {
                store.handoffClaims[opened.id]?.sessionID == source && store.parentClaims[opened.id]?.session == source
            }
            guard linked else { fail("FAIL in-app handoff target lost its source and task link") }

            print("PASS in-app handoff target keeps its source and task link")
        }
        if let opened = store.tabs.last, store.tabs.count > tabsBefore, target == .claude, let sessionID = opened.sessionID {
            store.fakeLiveSessions.append(LiveSession(pid: getpid(), sessionId: sessionID, cwd: opened.cwd, status: "idle", statusUpdatedAt: Date.now.timeIntervalSince1970 * 1000, startedAt: Date.now.timeIntervalSince1970 * 1000, version: "2.1.332"))
        }
        let deadline = Date.now + 60
        while Date.now < deadline, !((try? String(contentsOfFile: log, encoding: .utf8)).map { $0.contains("\r") || $0.hasSuffix("\(message)\n") } ?? false) {
            try? await Task.sleep(for: .milliseconds(250))
        }
        let received = (try? String(contentsOfFile: log, encoding: .utf8)) ?? ""
        let checks = [
            ("history header", received.contains(Handoff.openTag) && received.contains("Source harness: \(tab.agent.name)")),
            ("source session", received.contains("Source session: \(tab.sessionID ?? "-")")),
            ("message last", received.contains(Handoff.closeTag) && received.replacing("\u{1B}[201~", with: "").trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix(message)),
            ("submitted", received.hasSuffix("\r") || received.hasSuffix("\(message)\n")),
        ]
        print("handoff pty received \(received.utf8.count) bytes: \(received.prefix(160).debugDescription) ... \(received.suffix(60).debugDescription)")
        print("handoff pty checks \(checks.map { "\($0.0) \($0.1)" }.joined(separator: ", ")) \(checks.allSatisfy(\.1) ? "PASS" : "FAIL")")
        try? await Task.sleep(for: .seconds(1))
        save(".handoff-new.png")
        try? FileManager.default.removeItem(atPath: log)
    }
}
#endif
