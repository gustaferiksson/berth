#if DEBUG
import AppKit
import BerthCore
import Foundation
import SwiftUI

extension Snapshot {
    static let tasksFirst = output != nil && UserDefaults.standard.bool(forKey: "snapshotTasksFirst") ? SnapshotTasksFirst() : nil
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
        store.parentLinks = ["b4": "b1", "c2": "c1", "c3": "c1", "d2": "d1"]
        for id in ["a3", "c3"] { store.markUnread(id) }

        for (title, repo) in [("swift test", "berth"), ("pnpm dev", "web")] {
            store.openShell(cwd: root.appending(path: repo).path, command: "/bin/sh -c 'printf \"\\033]2;\(title)\\007\"; exec /bin/sleep 600'")
        }

        let previousCommand = Snapshot.launchCommandOverride
        Snapshot.launchCommandOverride = "/bin/cat"
        defer { Snapshot.launchCommandOverride = previousCommand }
        let driven = ["b4", "c2"]
        for session in sessions where driven.contains(session.id) || session.id == "b2" || session.id == "a1" {
            guard let tab = store.openSession(session.agent, cwd: session.cwd, resuming: session.id, checkout: .main, selectsTab: session.id == "a1") else {
                Snapshot.fail("could not open Tasks First fixture tab for \(session.id)")
            }

            if driven.contains(session.id) { store.controlDrives.beginWait(tab.uuidString) }
        }
        store.refreshControlDrives()
        store.refreshLive()
        if UserDefaults.standard.bool(forKey: "snapshotUnloadCascade") { proveUnloadCascade(in: store) }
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
