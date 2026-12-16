#if DEBUG
import AppKit
import BerthCore
import Darwin
import Foundation
import GhosttyTerminal

extension Snapshot {
    static let controlTasksFixture: (parent: SessionSummary, delegate: SessionSummary, task: StoredTask)? = {
        guard UserDefaults.standard.bool(forKey: "snapshotControlTasks") else { return nil }

        let cwd = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        let parent = SessionSummary(id: "control-tasks-parent", cwd: cwd, title: "Plan the export", lastActivity: .now)
        let delegate = SessionSummary(id: "control-tasks-delegate", cwd: cwd, title: "Check CSV quoting", lastActivity: .now)
        let task = StoredTask(id: "task:control-tasks", name: "Usage export", origin: .local, sessionIDs: [parent.id])
        return (parent, delegate, task)
    }()

    private(set) static var controlTasksChild: SessionSummary?

    static func captureControlTasks(store: Store, window: NSWindow, output: URL) async {
        let realHome = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) }
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], !home.isEmpty, home != realHome, !store.persistsTabs,
              UserDefaults.standard.bool(forKey: ControlService.enabledKey), Store.isEnabled(.codex),
              let tool = ControlService.cliTool, let fixture = controlTasksFixture
        else { fail("FAIL: -snapshotControlTasks needs a temporary CFFIXED_USER_HOME, -controlEnabled YES, -codexEnabled YES and the embedded berth-cli") }
        guard !store.opensAreProbed else { fail("FAIL: -snapshotControlTasks needs real tabs. Run it on its own.") }

        store.control.update()
        let readyTitle = "Control task fixture ready"
        launchCommandOverride = #"/bin/sh -c 'printf "\033]0;\#(readyTitle)\007"; exec cat'"#
        let parent = fixture.parent
        guard let caller = store.openSession(.claude, cwd: parent.cwd, resuming: parent.id, checkout: .main) else {
            fail("FAIL: could not open the fixture Claude tab")
        }

        store.activate(.tab(caller))
        let environment = store.control.environment(for: caller)
        guard !environment.isEmpty else { fail("FAIL: could not start agent control. \(store.control.failure ?? "The caller has no control environment.")") }

        let opened = await runControlCLI(tool, arguments: ["open-session", "--agent", "codex", "--cwd", parent.cwd, "--", "Check the export"], environment: environment)
        launchCommandOverride = nil
        guard opened.status == 0 else { fail("FAIL: berth open-session --agent codex was rejected. \(opened.output)") }

        let tabID = opened.output
        guard !tabID.isEmpty, let childTab = store.tabs.first(where: { $0.id.uuidString.lowercased().hasPrefix(tabID.lowercased()) }),
              childTab.kind == .claude, childTab.agent == .codex, childTab.sessionID == nil, store.selectedTabID == childTab.id,
              store.parentClaims[childTab.id] == nil, store.control.openedBy[childTab.id] == caller
        else { fail("FAIL: open-session did not select an unlinked, caller-owned Codex tab. \(tabID)") }

        print("PASS open-session --agent codex selected caller-owned tab \(tabID) with no pending parent claim")
        let now = Date.now
        let child = SessionSummary(id: "control-tasks-child", cwd: childTab.cwd, title: "Check the export", lastActivity: now, agent: .codex, startedAt: now)
        controlTasksChild = child
        store.delegateSessionIDs.insert(fixture.delegate.id)
        store.setParentLink(child: fixture.delegate.id, parent: parent.id)
        for session in [parent, child, fixture.delegate] {
            store.fakeLiveSessions.append(LiveSession(pid: 0, sessionId: session.id, cwd: session.cwd, status: "busy"))
        }
        store.refresh()
        await store.waitForScan()
        guard store.tab(forSession: child.id)?.id == childTab.id else { fail("FAIL: the Codex tab did not claim fixture session \(child.id)") }
        guard store.parentLinks[child.id] == nil, !store.pendingChildJoins.contains(child.id), store.task(containing: child.id) == nil else {
            fail("FAIL: the claimed Codex session has a parent or task")
        }

        print("PASS Codex tab claimed \(child.id) with no parent or shared task")
        let layout = store.sidebarLayout(filter: "", status: .all)
        let groups = (layout.active.map { [$0] } ?? []) + layout.groups
        guard groups.flatMap(\.entries).contains(.session(child.id)), !layout.childIDs.values.joined().contains(child.id),
              store.rowState(of: store.liveBySession[child.id]) != nil, layout.childIDs[parent.id] == [fixture.delegate.id]
        else { fail("FAIL: the opened session must have a top-level row with status and the delegate must nest") }

        print("PASS the opened session has a top-level row with status and the delegate nests")
        let deadline = Date.now + 5
        while childTab.terminal.title != readyTitle, Date.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard childTab.terminal.title == readyTitle else { fail("FAIL: the Codex fixture command did not start") }

        let sent = await runControlCLI(tool, arguments: ["send", tabID, "x"], environment: environment)
        guard sent.status == 0 else { fail("FAIL: berth send \(tabID) x. \(sent.output)") }

        async let waited = runControlCLI(tool, arguments: ["wait", tabID, "--timeout", "2"], environment: environment)
        try? await Task.sleep(for: .milliseconds(500))
        guard let image = image(of: window), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), !png.isEmpty else {
            fail("FAIL: could not capture the sidebar PNG")
        }

        do {
            try png.write(to: output, options: .atomic)
        } catch {
            fail("FAIL: could not write the sidebar PNG. \(error)")
        }
        guard store.controlledTabs.contains(childTab.id) else { fail("FAIL: the driven child is missing its controlled state") }

        print("PASS the child is controlled after send and during wait")

        let waitResult = await waited
        guard waitResult.status != 0, waitResult.output.contains("Timed out") else { fail("FAIL: berth wait did not time out with the child still open. \(waitResult.output)") }

        print("PASS drove the child with send and wait and wrote \(output.path)")
        let listed = await runControlCLI(tool, arguments: ["task", "ls", "--json"], environment: environment)
        guard listed.status == 0, let list = try? JSONDecoder().decode(ControlResponse.self, from: Data(listed.output.utf8)),
              let task = list.tasks?.first(where: { $0.id == fixture.task.id })
        else {
            fail("FAIL: berth task ls --json did not list the parent's task. \(listed.output)")
        }
        guard Set(task.sessions.map(\.id)) == [parent.id, fixture.delegate.id],
              list.ungrouped?.contains(where: { $0.id == child.id && $0.tab == tabID }) == true else {
            fail("FAIL: berth task ls --json did not list the opened session separately from \(task.id)")
        }

        print("PASS berth task ls --json lists the opened session as ungrouped")
        let folder = URL(filePath: parent.cwd).appending(path: "open-path-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        } catch {
            fail("FAIL: could not create the open-path fixture folder. \(error)")
        }

        launchCommandOverride = "/bin/cat"
        let path = await runControlCLI(tool, arguments: ["open", folder.path, "--background"], environment: environment)
        launchCommandOverride = nil
        guard path.status == 0, let pathTab = store.tabs.first(where: { ControlService.shortID($0.id) == path.output }),
              store.control.openedBy[pathTab.id] == caller, store.parentClaims[pathTab.id] == nil,
              pathTab.sessionID.map({ store.parentLinks[$0] == nil && !store.pendingChildJoins.contains($0) }) ?? true
        else { fail("FAIL: open <path> did not create an unlinked, caller-owned tab. \(path.output)") }

        print("PASS open <path> created an unlinked, caller-owned tab")
        store.close(pathTab.id)
        try? FileManager.default.removeItem(at: folder)
        if !Store.isEnabled(.antigravity) {
            let disabled = await runControlCLI(tool, arguments: ["open-session", "--agent", "antigravity"], environment: environment)
            guard disabled.status != 0, disabled.output.contains("Antigravity is disabled"), disabled.output.contains("Settings > General > Antigravity") else {
                fail("FAIL: open-session did not explain how to enable Antigravity. \(disabled.output)")
            }

            print("PASS open-session refused disabled Antigravity")
        }
        store.isTerminating = true
        ProcessAncestry.hangUpDescendants()
        exit(0)
    }
}
#endif
