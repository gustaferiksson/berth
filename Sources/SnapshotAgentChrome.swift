#if DEBUG
import BerthCore
import Foundation

extension Snapshot {
    static func driveAgentChrome(_ mode: String, store: Store, tab: Tab, save: (String) -> Void) async {
        guard let model = store.conversationModels[tab.id], let sessionID = tab.sessionID else { exit(1) }

        let harness = tab.agent.harness
        let parts = mode.split(separator: ":", maxSplits: 1).map(String.init)
        let catalog = [HarnessModel(slug: "gemini-4-neon-high", title: "Gemini 4 Neon (High)"), HarnessModel(slug: "gemini-4-neon-low", title: "Gemini 4 Neon (Low)")]
        if harness.modelSwitching != nil { store.modelCatalogs[tab.agent] = catalog }
        try? await Task.sleep(for: .seconds(2))
        let context = model.context.map { "\($0.model) \($0.tokens.map(String.init) ?? "-")/\($0.window.map(String.init) ?? "-")" } ?? "none"
        print("chrome \(tab.agent.name) context \(context), mode \(model.shownPermissionMode ?? "none"), model switching \(harness.modelSwitching != nil), effort menu \(harness.supports(.modelEffortMenu)), attachments \(harness.supports(.attachments)), bash mode \(harness.supports(.bashMode)), permission modes \(harness.supports(.permissionModes)), handoff targets \(store.handoffTargets(from: tab).map(\.name))")
        let log = UserDefaults.standard.string(forKey: "snapshotConversationRawLog")
        let received = { (log.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? "").replacing("\u{1B}[201~", with: "").replacing("\u{1B}[200~", with: "") }
        store.fakeLiveSessions.append(LiveSession(pid: getpid(), sessionId: sessionID, cwd: tab.cwd, status: "idle", statusUpdatedAt: Date.now.timeIntervalSince1970 * 1000, startedAt: Date.now.timeIntervalSince1970 * 1000, version: "1.0.0"))
        store.refreshLive()

        if parts[0] == "model", parts.count == 2 {
            await model.chooseModel(parts[1])
            try? await Task.sleep(for: .seconds(1))
            let bytes = received()
            let expected = switch harness.modelSwitching?.action(parts[1], catalog) {
            case let .submit(text)?: text + "\r"
            case let .picker(command, keys)?: command + "\r" + keys.map { key in if case let .digit(number) = key { String(number) } else { "s" } }.joined()
            case nil: ""
            }
            print("chrome model notice \(model.notice ?? "none"), shown \(model.shownModelSlug ?? "none"), pty \(bytes.debugDescription) \(bytes == expected && model.shownModelSlug == parts[1] ? "PASS" : "FAIL")")
        } else if parts[0] == "mode", let count = parts.last.flatMap(Int.init) {
            var shown = [model.shownPermissionMode ?? "none"]
            for _ in 0..<count {
                model.cycleMode()
                try? await Task.sleep(for: .milliseconds(300))
                shown.append(model.shownPermissionMode ?? "none")
            }
            let presses = received().components(separatedBy: "\u{1B}[Z").count - 1
            print("chrome mode steps \(shown.joined(separator: " > ")), shift-tab presses \(presses) \(presses == count ? "PASS" : "FAIL")")
        } else if parts[0] == "handoff", parts.count == 2, let variable = Agent.allCases.compactMap(\.harness.launchPromptVariable).first, let target = Agent.allCases.first(where: { $0 != tab.agent && $0.harness.launchPromptVariable == variable }) {
            let promptLog = "/tmp/berth-chrome-\(ProcessInfo.processInfo.processIdentifier).log"
            try? FileManager.default.removeItem(atPath: promptLog)
            launchCommandOverride = "/bin/zsh -c 'printf \"%s\" \"$\(variable)\" >> \"\(promptLog)\"; sleep 30'"
            store.beginHandoff(from: tab.id, to: target)
            let tabsBefore = store.tabs.count
            model.setText(parts[1])
            await model.send()
            let deadline = Date.now + 20
            while Date.now < deadline, !FileManager.default.fileExists(atPath: promptLog) { try? await Task.sleep(for: .milliseconds(250)) }
            try? await Task.sleep(for: .seconds(1))
            let prompt = (try? String(contentsOfFile: promptLog, encoding: .utf8)) ?? ""
            let opened = store.tabs.last
            let checks = [
                ("tab opened", store.tabs.count == tabsBefore + 1 && opened?.agent == target),
                ("history header", prompt.contains(Handoff.openTag) && prompt.contains("Source harness: \(tab.agent.name)")),
                ("source session", prompt.contains("Source session: \(sessionID)")),
                ("message last", prompt.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix(parts[1])),
                ("link claimed", opened.map { store.handoffClaims[$0.id] != nil } == true),
            ]
            print("chrome handoff \(tab.agent.name) to \(target.name) notice \(model.notice ?? "none"), env \(prompt.utf8.count) bytes \(prompt.prefix(80).debugDescription), checks \(checks.map { "\($0.0) \($0.1)" }.joined(separator: ", ")) \(checks.allSatisfy(\.1) ? "PASS" : "FAIL")")
            try? FileManager.default.removeItem(atPath: promptLog)
        }
        try? await Task.sleep(for: .seconds(1))
        save(".chrome.png")
        ProcessAncestry.hangUpDescendants()
        exit(0)
    }
}
#endif
