#if DEBUG
import AppKit
import BerthCore
import Foundation
import GhosttyTerminal
import UniformTypeIdentifiers

extension Snapshot {
    private static func eventually(_ seconds: Double, _ condition: () -> Bool) async -> Double? {
        let started = Date.now
        while Date.now.timeIntervalSince(started) < seconds {
            if condition() { return Date.now.timeIntervalSince(started) }

            try? await Task.sleep(for: .milliseconds(250))
        }
        return condition() ? Date.now.timeIntervalSince(started) : nil
    }

    private static func report(_ name: String, _ passed: Bool, _ detail: String = "") {
        print("handoff-live \(passed ? "PASS" : "FAIL") \(name) \(detail)")
        fflush(stdout)
    }

    private static func firstPrompt(_ agent: Agent, in tab: Tab, store: Store) async -> String? {
        let text = "Reply with only the word ok"
        if agent == .claude {
            guard await eventually(90, { store.liveBySession[tab.sessionID ?? ""] != nil }) != nil, let session = tab.sessionID else { return nil }

            _ = await store.submit(text, files: [], to: session)
            return session
        }

        tab.terminal.paste(text: text)
        try? await Task.sleep(for: .milliseconds(500))
        tab.terminal.sendKey(.enter)
        return await eventually(120) { store.tabs.first { $0.id == tab.id }?.sessionID != nil } == nil ? nil : store.tabs.first { $0.id == tab.id }?.sessionID
    }

    static func captureHandoffLive(route: String, store: Store, window: NSWindow, output: URL) async -> Never {
        let folder = UserDefaults.standard.string(forKey: "snapshotHandoffLiveFolder") ?? ""
        let parts = route.split(separator: ":").map(String.init)
        let agents = parts.last?.split(separator: ">").compactMap { Agent(rawValue: String($0)) } ?? []
        guard parts.count == 2, agents.count == 2, !folder.isEmpty, FileManager.default.fileExists(atPath: folder), agents.allSatisfy(Store.isEnabled), store.isConversationEnabled else {
            fail("-snapshotHandoffLive handoff|delegate:<agent>><agent> needs -snapshotHandoffLiveFolder, both agents enabled and -conversationEnabled YES")
        }

        let source = agents[0]
        let target = agents[1]
        let message = "Continue and reply with only the word done"
        store.showsReviewPanel = UserDefaults.standard.bool(forKey: GeneralSettings.reviewKey)
        let agyModel = LaunchOptions(model: "claude-sonnet-5-5-low")
        guard let sourceID = store.openSession(source, cwd: folder, checkout: .main, options: source == .antigravity ? agyModel : nil) else { fail("could not open \(source.name)") }

        try? await Task.sleep(for: .seconds(8))
        if let tab = store.tabs.first(where: { $0.id == sourceID }) {
            if source == .claude { tab.terminal.sendKey(TerminalKeyPress(.arrowDown)) }
            tab.terminal.sendKey(.enter)
        }
        try? await Task.sleep(for: .seconds(6))
        guard let sourceTab = store.tabs.first(where: { $0.id == sourceID }), let sourceSession = await firstPrompt(source, in: sourceTab, store: store) else { fail("the \(source.name) source session never started") }

        store.selectedTabID = sourceID
        store.setConversation(true)
        let sourceReady = await eventually(120) { store.sessionsByID[sourceSession] != nil && store.liveBySession[sourceSession].map { $0.status == "idle" } == true && store.conversationModels[sourceID]?.turns.isEmpty == false }
        report("source ready", sourceReady != nil, "\(source.name), title \(store.sessionsByID[sourceSession]?.title ?? "none")")
        let sourceTitle = store.sessionsByID[sourceSession]?.title
        store.pin(sourceSession)
        store.pullRequestMemory.add(PullRequestLink(repository: "acme/web", number: 7), root: folder, to: sourceSession)

        let before = Set(store.tabs.map(\.id))
        if parts[0] == "handoff" {
            store.beginHandoff(from: sourceID, to: target)
            if target == .antigravity { store.handoffLaunch[sourceID]?.model = agyModel.model ?? "" }
            store.conversationModels[sourceID]?.setText(message)
            await store.conversationModels[sourceID]?.send()
            report("handoff accepted", store.conversationModels[sourceID]?.notice == nil, store.conversationModels[sourceID]?.notice ?? "no notice")
        } else {
            guard let tool = ControlService.cliTool, UserDefaults.standard.bool(forKey: ControlService.enabledKey) else { fail("delegate needs -controlEnabled YES") }

            store.control.update()
            let opened = await runControlCLI(tool, arguments: ["open-session", "--agent", target.rawValue] + (UserDefaults.standard.bool(forKey: "snapshotHandoffLiveForeground") ? [] : ["--background"]) + ["--cwd", folder, "--", message], environment: store.control.environment(for: sourceID))
            report("open-session accepted", opened.status == 0, opened.output)
        }
        guard let newTab = store.tabs.first(where: { !before.contains($0.id) && $0.kind == .claude }) else { fail("no new tab opened") }

        let reviewBeforeClaim = store.tabs.first { $0.id == newTab.id }?.sessionID == nil
        store.selectedTabID = newTab.id
        store.prepareReviewModel()
        report("review before claim", store.primaryReviewModel != nil || !reviewBeforeClaim, "folder \(store.primaryReviewModel?.folder ?? "none")")
        report("title before claim", parts[0] != "handoff" || store.sessionTitle(of: newTab) == sourceTitle, "\(store.sessionTitle(of: newTab) ?? "none") of \(store.tabs.first { $0.id == newTab.id }?.title(terminalTitle: "", sessionTitle: store.sessionTitle(of: newTab)) ?? "?")")
        let claimed = await eventually(90) { store.tabs.first { $0.id == newTab.id }?.sessionID != nil }
        report("claimed", claimed != nil, claimed.map { "after \(String(format: "%.1f", $0)) s" } ?? "never")
        guard let newSession = store.tabs.first(where: { $0.id == newTab.id })?.sessionID else { print("handoff-live terminal title \(store.tabs.first { $0.id == newTab.id }?.terminal.title ?? "none"), selected \(store.selectedTabID == newTab.id)"); teardownHandoffLive(store, [sourceID, newTab.id], sourceSession); fail("the \(target.name) tab was never linked to a session") }

        store.setConversation(true)
        let populated = await eventually(150) {
            guard let turns = store.conversationModels[newTab.id]?.turns else { return false }

            return turns.contains { $0.prompt?.text.contains("Continue") == true || $0.prompt?.text.contains(message) == true }
        }
        report("conversation populated", populated != nil, "turns \(store.conversationModels[newTab.id]?.turns.count ?? 0), after \(populated.map { String(format: "%.1f", $0) } ?? "never") s")
        let replied = await eventually(60) { store.conversationModels[newTab.id]?.turns.contains { !$0.parts.isEmpty } == true }
        print("handoff-live INFO assistant activity \(replied != nil)")
        let title = store.sessionsByID[newSession]?.title
        if parts[0] == "handoff" { report("title carried", title == sourceTitle || store.sessionsByID[newSession]?.titleIsDerived == false, title ?? "none") }
        let sourceTask = store.task(containing: sourceSession)?.id
        if parts[0] == "handoff" {
            report("same task", sourceTask != nil && store.task(containing: newSession)?.id == sourceTask, "\(sourceTask ?? "none")")
        } else {
            report("independent session", store.parentLinks[newSession] == nil && (sourceTask == nil || store.task(containing: newSession)?.id != sourceTask))
        }
        if parts[0] == "handoff" {
            let inherited = await eventually(20) { store.pinnedSessions.contains { $0.id == newSession } && store.sessionsByID[newSession]?.pullRequests.contains { $0.number == 7 } == true }
            report("pin and pull request inherited", inherited != nil)
        }
        store.prepareReviewModel()
        report("review", store.primaryReviewModel.map { URL(filePath: $0.folder).resolvingSymlinksInPath().path == URL(filePath: folder).resolvingSymlinksInPath().path } == true, "folder \(store.primaryReviewModel?.folder ?? "none")")
        if parts[0] == "handoff" { report("handoff link", store.handoffLinks[newSession]?.sessionID == sourceSession) }
        let remote: RemoteSession? = if case let .sessions(groups, _, _, _) = store.remote.sessionsMessage { groups.flatMap(\.sessions).first { $0.id == newSession } } else { nil }
        report("remote payload", remote != nil && remote?.title == store.sessionsByID[newSession]?.title, remote?.title ?? "missing")

        try? await Task.sleep(for: .seconds(2))
        if let image = image(of: window) {
            let sidebar = Int(320 * (window.screen?.backingScaleFactor ?? 2))
            if let cropped = image.cropping(to: CGRect(x: sidebar, y: 0, width: image.width - sidebar, height: image.height)),
               let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(destination, cropped, nil)
                CGImageDestinationFinalize(destination)
            }
        }
        teardownHandoffLive(store, [sourceID, newTab.id], sourceSession)
        exit(0)
    }

    private static func teardownHandoffLive(_ store: Store, _ tabs: [Tab.ID], _ sourceSession: String) {
        store.unpin(sourceSession)
        for tab in tabs { store.close(tab) }
        ProcessAncestry.hangUpDescendants()
    }
}
#endif
