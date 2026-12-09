#if DEBUG
import AppKit
import BerthCore
import Foundation

extension Snapshot {
    static func captureControl(store: Store, window: NSWindow, output: URL) async {
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil, let tool = ControlService.cliTool else {
            FileHandle.standardError.write(Data("snapshot: -snapshotControl needs CFFIXED_USER_HOME and the embedded berth-cli\n".utf8))
            exit(1)
        }

        let staleHook = #"[ -z "$BERTH_TAB_ID" ] || printf 'stale hint'"#
        for agent in Agent.allCases {
            let handler = ["type": "command", "command": staleHook]
            let staleRoot: [String: Any] = agent == .antigravity ? ["berth": ["SessionStart": [handler]]] : ["hooks": ["SessionStart": [["hooks": [handler]]]]]
            let staleSettings = try? JSONSerialization.data(withJSONObject: staleRoot)
            let skillFile = ControlInstaller.skillFile(for: agent)
            let hooksFile = ControlInstaller.hooksFile(for: agent)
            try? FileManager.default.createDirectory(at: skillFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data("---\nname: berth\n---\nBERTH_TAB_ID, stale".utf8).write(to: skillFile)
            try? staleSettings?.write(to: hooksFile)
        }
        store.control.update()
        for agent in Agent.allCases {
            let skillRefreshed = (try? String(contentsOf: ControlInstaller.skillFile(for: agent), encoding: .utf8)) == ControlInstall.skill
            let hookRefreshed = ControlInstall.hasHook(in: try? Data(contentsOf: ControlInstaller.hooksFile(for: agent)), agent: agent)
            print("\(agent.rawValue) skill refreshed \(skillRefreshed), hook refreshed \(hookRefreshed)")
        }
        let caller = UUID()
        store.openShell(cwd: NSHomeDirectory(), command: "exec cat", id: caller)
        let environment = store.control.environment(for: caller)
        print("tab environment keys \(store.control.environment(for: caller).keys.sorted()), failure \(store.control.failure ?? "none")")

        func berth(_ arguments: String..., environment: [String: String] = environment) async -> String {
            let result = await runControlCLI(tool, arguments: arguments, environment: environment)
            return "[\(result.status)] \(result.output)"
        }

        await print("ls: \(berth("ls"))")
        let folder = FileManager.default.temporaryDirectory
        let missingFolder = folder.appending(path: UUID().uuidString)
        await print("open-session in temp folder \(berth("open-session", "--cwd", folder.path, "--background", "--", "hello"))")
        await print("open-session in missing folder \(berth("open-session", "--cwd", missingFolder.path, "--background", "--", "hello"))")
        let scratch = folder.appending(path: UUID().uuidString)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let note = scratch.appending(path: "team-plan.md")
        try? Data("plan".utf8).write(to: note)
        await print("open folder \(berth("open", scratch.path, "--background"))")
        await print("open file \(berth("open", note.path))")
        await print("open missing path \(berth("open", missingFolder.path))")
        await print("open without path \(berth("open"))")
        print("probeOpened calls \(store.probeOpened.map { "\($0.agent.rawValue) \($0.cwd) \($0.start)" })")

        let finished = await berth("open-terminal", "--background", "--", "sh", "-c", "echo done-marker; exit 7")
        print("open finishing command: \(finished)")
        let finishedID = finished.split(separator: " ").last.map(String.init) ?? ""
        await print("wait: \(berth("wait", finishedID, "--timeout", "20"))")

        let opened = await berth("open-terminal", "--background", "--", "echo capture-marker; exec cat")
        let id = opened.split(separator: " ").last.map(String.init) ?? ""
        print("open long command: \(opened), selected tab unchanged \(store.selectedTabID == caller)")
        try? await Task.sleep(for: .seconds(2))
        await print("send: \(berth("send", id, "typed-text"))")
        try? await Task.sleep(for: .seconds(1))
        await print("capture: \(berth("capture", id))")
        await print("ls json: \(berth("ls", "--json"))")
        await print("send to own tab: \(berth("send", String(caller.uuidString.prefix(8)), "x"))")
        await print("close own tab: \(berth("close", String(caller.uuidString.prefix(8))))")
        await print("wait with timeout: \(berth("wait", id, "--timeout", "1"))")
        await print("close opened: \(berth("close", id)), tab still open \(store.tabs.contains { $0.id.uuidString.lowercased().hasPrefix(id) })")
        await print("wrong token: \(berth("ls", environment: environment.merging([ControlEnvironment.token: "guess"]) { _, new in new }))")
        await print("no environment: \(berth("ls", environment: [:]))")

        if let sessionClone = UserDefaults.standard.string(forKey: "snapshotControlSessionClone"),
           let pullRequestClone = UserDefaults.standard.string(forKey: "snapshotControlPullRequestClone") {
            let sessionTab = UUID()
            let sessionID = "snapshot-control-review"
            store.openShell(cwd: sessionClone, command: "exec cat", id: sessionTab)
            store.tabs.replaceAll(store.tabs.map { $0.id == sessionTab ? Tab(id: $0.id, kind: .claude, cwd: sessionClone, sessionID: sessionID, terminal: $0.terminal) : $0 })
            let owned = UUID()
            store.openShell(cwd: sessionClone, command: "exec cat", id: owned, parent: sessionTab)
            let ownedEnvironment = store.control.environment(for: owned)
            let before = store.tabs.count
            let api = await berth("show-pr", "1445", "--json", environment: ownedEnvironment)
            let missing = await berth("show-pr", "https://github.com/acme/billing-tools/pull/1445", environment: ownedEnvironment)
            let billing = await berth("show-pr", "https://github.com/acme/billing/pull/1445", "--repo", pullRequestClone, "--json", environment: ownedEnvironment)
            let repeated = await berth("show-pr", "https://github.com/Acme/Billing/pull/1445", environment: ownedEnvironment)
            let model = store.reviewModel
            let entries = store.sessionReviewPullRequests(of: sessionID, changes: model?.changes, excluding: nil)
            let repositories = entries.map(\.id.repository).sorted()
            let expanded = entries.allSatisfy { model?.expandedPullRequests.contains($0.id) == true && model?.pullRequestFiles[$0.location]?.files.isEmpty == false }
            let document = model?.selectedDocument
            print("show-pr number \(api)")
            print("show-pr no clone \(missing)")
            print("show-pr URL \(billing)")
            print("show-pr repeat \(repeated)")
            print("show-pr review repositories \(repositories), expanded \(expanded), selected \(document?.path ?? "-"), clone \(document?.root ?? "-")")
            guard api.hasPrefix("[0]"), billing.hasPrefix("[0]"), repeated.hasPrefix("[0]"),
                  missing.hasPrefix("[1]"), missing.contains("No local clone"), missing.contains("--repo <path>"),
                  store.showsReviewPanel, store.selectedTabID == sessionTab, store.tabs.count == before,
                  repositories == ["acme/api", "acme/billing"], expanded, store.reviewScopes[sessionID] == ReviewScope.pullRequests.rawValue,
                  let document, document.pullRequestLink?.repository == "acme/billing",
                  document.root == pullRequestClone, model?.isReadOnly(document) == true, model?.contents[document] != nil
            else {
                FileHandle.standardError.write(Data("show-pr control snapshot failed\n".utf8))
                exit(1)
            }
        }

        if let sessionClone = UserDefaults.standard.string(forKey: "snapshotControlSessionClone"),
           let worktree = UserDefaults.standard.string(forKey: "snapshotControlReviewFolder") {
            let sessionTab = UUID()
            let sessionID = "snapshot-control-review-folder"
            store.openShell(cwd: sessionClone, command: "exec cat", id: sessionTab)
            store.tabs.replaceAll(store.tabs.map { $0.id == sessionTab ? Tab(id: $0.id, kind: .claude, cwd: sessionClone, sessionID: sessionID, terminal: $0.terminal) : $0 })
            store.activate(.tab(sessionTab))
            store.showsReviewPanel = true
            let owned = UUID()
            store.openShell(cwd: sessionClone, command: "exec cat", id: owned, parent: sessionTab)
            let ownedEnvironment = store.control.environment(for: owned)
            let own = await berth("review", "add", sessionClone, environment: ownedEnvironment)
            let missing = await berth("review", "add", folder.appending(path: UUID().uuidString).path, environment: ownedEnvironment)
            let plain = await berth("review", "add", folder.path, environment: ownedEnvironment)
            let added = await berth("review", "add", worktree, environment: ownedEnvironment)
            let repeated = await berth("review", "add", worktree, "--json", environment: ownedEnvironment)
            let listed = await berth("review", "folders", environment: ownedEnvironment)
            for model in store.sessionReviewModels { await model.load() }
            let changes = store.sessionReviewModels.compactMap(\.changes).first { $0.root.hasSuffix("/" + URL(filePath: worktree).lastPathComponent) }
            let committed = changes?.committed.map(\.path).sorted() ?? []
            let uncommitted = changes?.uncommitted.map(\.path).sorted() ?? []
            print("review add own folder \(own)")
            print("review add missing folder \(missing)")
            print("review add non-repository \(plain)")
            print("review add \(added)")
            print("review add again \(repeated)")
            print("review folders \(listed)")
            print("review group \(changes?.branch ?? "-"), committed \(committed), uncommitted \(uncommitted)")
            guard own.hasPrefix("[1]"), own.contains("own folder"), missing.hasPrefix("[1]"), plain.hasPrefix("[1]"), plain.contains("not inside a Git work tree"),
                  added.hasPrefix("[0]"), repeated.hasPrefix("[0]"), repeated.contains("already in Review"), listed.hasPrefix("[0]"), listed.contains(URL(filePath: worktree).lastPathComponent),
                  store.reviewRepositories[sessionID]?.count == 1, committed.count + uncommitted.count == 3
            else {
                FileHandle.standardError.write(Data("review add control snapshot failed\n".utf8))
                exit(1)
            }

            try? await Task.sleep(for: .seconds(1))
            guard let image = image(of: window), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { exit(1) }

            try? png.write(to: output)
            let removed = await berth("review", "remove", worktree, environment: ownedEnvironment)
            let after = await berth("review", "folders", environment: ownedEnvironment)
            print("review remove \(removed), folders after \(after), groups \(store.reviewRepositories[sessionID]?.count ?? 0)")
            store.isTerminating = true
            ProcessAncestry.hangUpDescendants()
            exit(removed.hasPrefix("[0]") && after == "[0]" && store.reviewRepositories[sessionID] == nil ? 0 : 1)
        }

        guard let image = image(of: window), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { exit(1) }

        try? png.write(to: output)
        store.isTerminating = true
        ProcessAncestry.hangUpDescendants()
        exit(0)
    }

    static func runControlCLI(_ tool: URL, arguments: [String], environment: [String: String]) async -> (status: Int32, output: String) {
        await Task.detached {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = tool
            process.arguments = arguments
            process.environment = environment
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
            } catch {
                return (1, error.localizedDescription)
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }.value
    }
}
#endif
