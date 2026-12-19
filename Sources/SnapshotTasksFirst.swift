#if DEBUG
import AppKit
import BerthCore
import Foundation
import SwiftUI

extension Snapshot {
    static let delegateSidebar = UserDefaults.standard.string(forKey: "snapshotDelegateSidebar")
    static let tasksFirst = output != nil && (UserDefaults.standard.bool(forKey: "snapshotTasksFirst") || delegateSidebar != nil) ? SnapshotTasksFirst() : nil
}

struct SnapshotTasksFirst {
    let sessions: [SessionSummary]
    let repositories: [String: String?]
    let pullRequests: [PullRequestBranch: PullRequest?]
    private let root: URL

    let tasks = TaskState(tasks: [
        StoredTask(id: "task:t1", name: "Live Activity polish", origin: .local, sessionIDs: ["a1", "a2", "a3"]),
        StoredTask(id: "task:t2", name: "Usage export fails on CI", origin: .local, sessionIDs: ["b1", "b2", "b3", "b4"]),
        StoredTask(id: "task:t3", name: "Agy CLI provider", origin: .local, sessionIDs: ["c1", "c2", "c3"]),
        StoredTask(id: "task:t4", name: "Fix the toolbar overlap in the Mac app", origin: .agent, sessionIDs: ["d1", "d2"]),
    ])

    init() {
        let root = FileManager.default.temporaryDirectory.appending(path: "berth-tasks-first-\(UUID().uuidString)")
        self.root = root
        let repoNames = ["berth-remote", "berth", "crew", "web", "billing-api", "infra"]
        do {
            for name in repoNames {
                try FileManager.default.createDirectory(at: root.appending(path: name).appending(path: ".git"), withIntermediateDirectories: true)
            }
            try FileManager.default.createDirectory(at: root.appending(path: "dotfiles"), withIntermediateDirectories: true)
        } catch {
            Snapshot.fail("could not create Tasks First fixture folders: \(error)")
        }

        let owner = "berth-snapshot-fixtures"
        repositories = Dictionary(uniqueKeysWithValues: repoNames.map { (RepositoryRoot.resolve(root.appending(path: $0).path), "\(owner)/\($0)") })
        let now = Date.now
        func session(_ id: String, _ title: String, _ repo: String, _ branch: String, _ minutes: Double, agent: Agent = .claude) -> SessionSummary {
            SessionSummary(id: id, cwd: root.appending(path: repo).path, title: title, lastActivity: now - minutes * 60, branch: branch, agent: agent)
        }

        sessions = [
            session("a1", "Animate the lock screen progress ring", "berth-remote", "live-activity", 2),
            session("a2", "Refresh the push token from the Mac side", "berth", "live-activity", 6),
            session("a3", "Fix Dynamic Island text truncation", "berth-remote", "live-activity", 64, agent: .codex),
            session("b1", "Reproduce the CSV timeout locally", "web", "fix/usage-export", 4),
            session("b2", "Stream rows instead of buffering the file", "billing-api", "fix/usage-export", 25),
            session("b3", "Add a regression test for large exports", "web", "fix/usage-export", 180),
            session("b4", "Check the export in the Antigravity browser", "web", "fix/usage-export", 3, agent: .antigravity),
            session("c1", "Add an Antigravity provider to the CLI", "crew", "agy-provider", 1),
            session("c2", "Continue the provider work in Codex", "crew", "agy-provider", 15, agent: .codex),
            session("c3", "Write fixtures for the provider tests", "crew", "agy-fixtures", 40),
            session("d1", "Fix the toolbar overlap in the Mac app", "berth", "toolbar-overlap", 8),
            session("d2", "Check the approval sheet at narrow widths", "berth", "toolbar-overlap", 5, agent: .codex),
            session("l1", "Tidy the zsh startup time", "dotfiles", "main", 2880),
            session("l2", "Migrate Terraform state to S3", "infra", "state-migrate", 12),
        ]

        let requests: [(repo: String, branch: String, number: Int, title: String, checks: PullRequestChecks.State)] = [
            ("berth-remote", "live-activity", 131, "Polish the Live Activity", .running),
            ("berth", "live-activity", 812, "Refresh the Live Activity push token", .passed),
            ("web", "fix/usage-export", 412, "Fix the usage export timeout", .failed),
            ("billing-api", "fix/usage-export", 412, "Stream usage export rows", .failed),
            ("crew", "agy-fixtures", 57, "Add Antigravity provider fixtures", .passed),
        ]
        pullRequests = Dictionary(uniqueKeysWithValues: requests.map { request in
            let repository = "\(owner)/\(request.repo)"
            let url = URL(string: "https://github.com/\(owner)/\(request.number == 412 ? "web" : request.repo)/pull/\(request.number)")!
            return (PullRequestBranch(repository: repository, branch: request.branch),
                    PullRequest(number: request.number, url: url, title: request.title, state: .open, headRefName: request.branch, checks: request.checks))
        })
    }

    func prepare(store: Store) {
        let childWaits = UserDefaults.standard.bool(forKey: "snapshotChildWaiting")
        let activity = ["a1": "busy", "a2": "waiting", "b1": "busy", "b4": childWaits ? "waiting" : "busy", "c1": "busy", "c2": "busy", "d2": childWaits ? "waiting" : "busy", "l2": "waiting"]
        store.fakeLiveSessions = sessions.compactMap { session in
            activity[session.id].map { LiveSession(pid: 0, sessionId: session.id, cwd: session.cwd, status: $0) }
        }
        store.fakeLiveLines = [
            "a1": .doing("Editing ProgressRing.swift"),
            "a2": .waitsFor("Wants to run xcrun simctl push booted"),
            "b1": .doing("Running swift test"),
            "l2": .waitsFor("Which state file should the migration keep?"),
        ]
        store.parentLinks = ["b4": "b1", "c2": "c1", "c3": "c1", "d2": "d1"]
        if Snapshot.delegateSidebar == nil { store.delegateSessionIDs.formUnion(["b4", "c2", "d2"]) }
        for id in ["a3", "c3"] { store.markUnread(id) }

        for (title, repo) in [("swift test", "berth"), ("pnpm dev", "web")] {
            store.openShell(cwd: root.appending(path: repo).path, command: "/bin/sh -c 'printf \"\\033]2;\(title)\\007\"; exec /bin/sleep 600'")
        }

        let previousCommand = Snapshot.launchCommandOverride
        Snapshot.launchCommandOverride = "/bin/cat"
        defer { Snapshot.launchCommandOverride = previousCommand }
        let driven = ["b4", "c2"]
        for session in sessions where driven.contains(session.id) || session.id == "b2" || session.id == "a1" || Snapshot.delegateSidebar != nil && ["b1", "c3"].contains(session.id) {
            guard let tab = store.openSession(session.agent, cwd: session.cwd, resuming: session.id, checkout: .main, selectsTab: session.id == "a1") else {
                Snapshot.fail("could not open Tasks First fixture tab for \(session.id)")
            }

            if driven.contains(session.id) { store.controlDrives.beginWait(tab.uuidString) }
        }
        store.refreshControlDrives()
        store.refreshLive()
        if let mode = Snapshot.delegateSidebar { prepareDelegateSidebar(mode, store: store) }
        if UserDefaults.standard.bool(forKey: "snapshotUnloadCascade") { proveUnloadCascade(in: store) }
    }

    private func prepareDelegateSidebar(_ mode: String, store: Store) {
        guard let parent = store.tab(forSession: "b1"), let child = store.tab(forSession: "b4"),
              let childSession = store.sessionsByID["b4"] else { Snapshot.fail("delegate sidebar fixture tabs are missing") }

        store.parentLinks.merge(["a2": "a1", "a3": "a1", "d2": "b4"]) { _, parent in parent }
        store.handoffLinks["c2"] = HandoffLink(source: .claude, sessionID: "c1")
        store.delegateStates[child.id] = DelegateState(delegateID: ControlService.shortID(child.id), parentTab: parent.id, agent: child.agent, model: nil, title: childSession.title, startedAt: .now, status: .working)
        store.control.delegates[child.id] = DelegateRecord(parent: parent.id, agent: child.agent, title: childSession.title, model: nil, lastStatus: .working)
        store.linkChildTab(child.id, to: parent)
        store.delegateSessionIDs.formUnion(["a2", "a3", "d2"])
        store.fakeLiveSessions.removeAll { ["a2", "d2"].contains($0.sessionId) }
        for (id, status) in [("d2", "waiting"), ("c3", "busy")] {
            guard let session = store.sessionsByID[id] else { Snapshot.fail("delegate sidebar session \(id) is missing") }

            store.fakeLiveSessions.append(LiveSession(pid: 0, sessionId: id, cwd: session.cwd, status: status))
        }
        store.archiveKeepingTab("a2")
        store.snooze("a3", .until(.now + 3600))
        store.refreshLive()
        let unclaimed = UUID()
        store.openShell(cwd: child.cwd, command: "/bin/cat", id: unclaimed)
        store.tabs.replaceAll(store.tabs.map { $0.id == unclaimed ? Tab(id: unclaimed, kind: .claude, cwd: child.cwd, sessionID: nil, terminal: $0.terminal) : $0 })
        store.delegateStates[unclaimed] = DelegateState(delegateID: ControlService.shortID(unclaimed), parentTab: child.id, agent: .claude, model: nil, title: "Check delegate permissions", startedAt: .now, status: .waiting)
        store.selectedTabID = child.id
        store.showsDelegates = mode != "off"
        if mode == "check" { proveDelegateSidebar(store: store, child: child, unclaimed: unclaimed) }
    }

    private func proveDelegateSidebar(store: Store, child: Tab, unclaimed: Tab.ID) {
        func check(_ label: String, _ passes: Bool) {
            print("delegate sidebar \(passes ? "PASS" : "FAIL") \(label)")
            if !passes { Snapshot.fail("delegate sidebar \(label)") }
        }
        func listed(_ layout: SidebarLayout) -> Set<String> {
            let entries = ((layout.active.map { [$0] } ?? []) + layout.groups).flatMap(\.entries)
            return Set(entries.flatMap { $0.memberIDs.isEmpty ? [$0.id] : $0.memberIDs } + layout.attentionIDs + layout.pinnedIDs + layout.archivedIDs + layout.snoozedIDs)
        }

        let fixtures: Set = ["b4", "d2", "a2", "a3"]
        for grouping in GroupingMode.allCases {
            store.groupingMode = grouping
            store.showsDelegates = true
            let shown = store.sidebarLayout
            check("\(grouping.rawValue) shows Done and Snoozed delegates and the active ones on their parents", fixtures.isSubset(of: listed(shown).union(shown.childIDs.values.joined())) && shown.delegateTabIDs["b4"]?.contains(unclaimed) == true)
            check("\(grouping.rawValue) the delegate sits on its parent, not in a row", shown.childIDs["b1"]?.contains("b4") == true && !listed(shown).contains("b4"))
            check(
                "\(grouping.rawValue) an old open-session link keeps its own status and row",
                store.parentLinks["c3"] == "c1" && listed(shown).contains("c3") && !shown.childIDs.values.joined().contains("c3")
                    && !store.runningChildren(of: "c1").contains("c3")
            )
            store.showsDelegates = false
            let hidden = store.sidebarLayout
            check("\(grouping.rawValue) hides delegates from sections and shortcuts", fixtures.isDisjoint(with: listed(hidden)) && !store.sidebarOrderedTabs.contains { $0.id == child.id || $0.id == unclaimed })
            let needsYou = store.sidebarLayout(filter: "", status: .needsYou)
            check("\(grouping.rawValue) depth-two waits promote the root in both toggle states", [shown, hidden, needsYou].allSatisfy { layout in
                layout.attentionIDs.contains("b1") && layout.waitingDelegateCounts[.session("b1")] == 2
                    && !layout.attentionIDs.contains("d2") && !layout.attentionTabIDs.contains(unclaimed)
            })
            let working = store.sidebarLayout(filter: "", status: .working)
            check("\(grouping.rawValue) the old open-session link still matches Working", listed(working).contains("c3"))
            check(
                "\(grouping.rawValue) the in-app handoff keeps its link, task and normal working row",
                store.handoffLinks["c2"]?.sessionID == "c1" && store.parentLinks["c2"] == "c1"
                    && store.task(containing: "c2")?.sessionIDs.contains("c1") == true
                    && listed(hidden).contains("c2") && listed(working).contains("c2") && !shown.childIDs.values.joined().contains("c2")
                    && !listed(shown).contains("c1") && !listed(hidden).contains("c1")
            )
        }
        if let legacy = store.sessionsByID["c3"] {
            store.groupingMode = .tasks
            store.fakeLiveSessions.removeAll { $0.sessionId == legacy.id }
            store.fakeLiveSessions.append(LiveSession(pid: 0, sessionId: legacy.id, cwd: legacy.cwd, status: "waiting"))
            store.refreshLive()
            check("the old open-session link waits on its own row", store.sidebarLayout.attentionIDs.contains(legacy.id)
                && store.waitingChildCount(of: "c1", waitingDelegates: 0) == 0)
        }
        let filtered = store.sidebarLayout(filter: "delegate permissions", status: .all)
        let filteredTabs = (filtered.active.map { [$0] } ?? []) + filtered.groups
        check("text filter finds hidden delegates", listed(store.sidebarLayout(filter: "Antigravity browser", status: .all)).contains("b4")
            && filteredTabs.contains { $0.tabIDs.contains(unclaimed) })
        check("a selected hidden delegate leaves its parent unselected", !store.rowState(of: .session("b1")).isSelected)
        store.showsDelegates = true
        if let session = store.sessionsByID["b4"] {
            store.markUnread(session.id)
            check("delegates stay out of activity filters and unread state", !store.isUnread(session)
                && [SidebarStatus.working, .needsYou, .unread, .shell].allSatisfy { !store.matchesStatus($0, session) })
        }
        store.showsDelegates = false

        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil,
              Bundle.main.bundleIdentifier == "dev.gustaf.berth.delegate-sidebar-probe"
        else { Snapshot.fail("delegate sidebar persistence check needs CFFIXED_USER_HOME and the dev.gustaf.berth.delegate-sidebar-probe bundle identifier") }

        let defaults = UserDefaults.standard
        let keys = ["parentLinks", "delegateSessionIDs", SidebarSettings.showsDelegatesKey]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, previous) { defaults.set(value, forKey: key) } }

        let writer = Store()
        writer.parentLinks = store.parentLinks
        writer.delegateSessionIDs = store.delegateSessionIDs
        writer.showsDelegates = false
        let reloaded = Store()
        check("stored identity and toggle reload without in-memory delegation state", reloaded.delegateStates.isEmpty
            && reloaded.isDelegate("b4") && reloaded.parentLinks["b4"] == "b1" && !reloaded.showsDelegates
            && !reloaded.isDelegate("c3") && reloaded.parentLinks["c3"] == "c1")

        store.control.takeOver(child.id)
        let takenOver = store.sidebarLayout(filter: "", status: .working)
        check("Take Over restores a normal working row with delegates hidden", listed(takenOver).contains("b4") && !store.isDelegate("b4") && !store.delegateSessionIDs.contains("b4"))
    }

    private func proveUnloadCascade(in store: Store) {
        let report = { (name: String, passed: Bool) in print("unload cascade \(name) \(passed ? "PASS" : "FAIL")") }
        guard let parentSession = sessions.first(where: { $0.id == "c1" }),
              let parent = store.openSession(parentSession.agent, cwd: parentSession.cwd, resuming: "c1", checkout: .main, selectsTab: false)
        else { Snapshot.fail("could not open the cascade parent tab") }

        store.refreshLive()
        let children = store.runningChildren(of: "c1")
        report("running children found", children == ["c2"])
        store.unload([parent])
        let pending = store.confirmingUnload
        report("asks before unloading a parent with a running child", pending?.childTitles == ["Continue the provider work in Codex"] && store.tabs.contains { $0.id == parent })
        if let pending, let output = Snapshot.output { render(UnloadConfirmSheet(pending: pending, cancel: {}, confirm: {}), to: output) }
        store.confirmingUnload = nil
        _ = store.interrupt("c1")
        report("stop on the parent stops its running child", store.stoppedChildren == ["c2"])
        store.unload([parent])
        store.confirmUnload()
        report("confirming unloads the parent and its child", !store.tabs.contains { $0.id == parent } && store.tab(forSession: "c2") == nil)
    }

    private func render(_ sheet: UnloadConfirmSheet, to output: URL) {
        let renderer = ImageRenderer(content: sheet.background(.background).environment(\.colorScheme, .light))
        renderer.scale = 2
        let destination = URL(fileURLWithPath: "\(output.path).unload.png")
        guard let image = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
              (try? png.write(to: destination)) != nil
        else { Snapshot.fail("could not write \(destination.path)") }
    }
}
#endif
