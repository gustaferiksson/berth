#if DEBUG
import AppKit
import BerthCore
import Darwin
import Foundation
import GhosttyTerminal

extension Snapshot {
    static let controlTasksFixture: (parent: SessionSummary, task: StoredTask)? = {
        guard UserDefaults.standard.bool(forKey: "snapshotControlTasks") else { return nil }

        let cwd = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        let parent = SessionSummary(id: "control-tasks-parent", cwd: cwd, title: "Plan the export", lastActivity: .now)
        let task = StoredTask(id: "task:control-tasks", name: "Usage export", origin: .local, sessionIDs: [parent.id])
        return (parent, task)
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

        let opened = await runControlCLI(tool, arguments: ["open-session", "--agent", "codex", "--background", "--cwd", parent.cwd, "--", "child prompt"], environment: environment)
        launchCommandOverride = nil
        guard opened.status == 0 else { fail("FAIL: berth open-session --agent codex was rejected. \(opened.output)") }

        let tabID = opened.output
        guard !tabID.isEmpty, let childTab = store.tabs.first(where: { $0.id.uuidString.lowercased().hasPrefix(tabID.lowercased()) }),
              childTab.kind == .claude, childTab.agent == .codex, childTab.sessionID == nil, store.selectedTabID == caller
        else { fail("FAIL: open-session did not create an unclaimed background Codex tab. \(tabID)") }

        print("PASS open-session --agent codex opened background tab \(tabID)")
        let now = Date.now
        let child = SessionSummary(id: "control-tasks-child", cwd: childTab.cwd, title: "Check the export", lastActivity: now, agent: .codex, startedAt: now)
        controlTasksChild = child
        store.fakeLiveSessions.append(LiveSession(pid: 0, sessionId: child.id, cwd: child.cwd, status: "busy"))
        store.refresh()
        await store.waitForScan()
        guard store.tab(forSession: child.id)?.id == childTab.id else { fail("FAIL: the Codex tab did not claim fixture session \(child.id)") }

        print("PASS Codex tab claimed \(child.id)")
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

        let waitResult = await waited
        guard waitResult.status != 0, waitResult.output.contains("Timed out") else { fail("FAIL: berth wait did not time out with the child still open. \(waitResult.output)") }

        print("PASS drove the child with send and wait and wrote \(output.path)")
        let listed = await runControlCLI(tool, arguments: ["task", "ls", "--json"], environment: environment)
        guard listed.status == 0, let list = try? JSONDecoder().decode(SnapshotControlTaskList.self, from: Data(listed.output.utf8)) else {
            fail("FAIL: berth task ls --json did not list the parent's task. \(listed.output)")
        }

        let childTasks = list.tasks.filter { $0.sessionIDs.contains(child.id) }
        let membership = childTasks.map { "\($0.name) (\($0.id))" }.joined(separator: ", ")
        print("Child task membership from berth task ls --json for \(child.id) = \(membership.isEmpty ? "ungrouped" : membership)")
        guard let task = list.tasks.first(where: { $0.id == fixture.task.id }), task.sessionIDs.contains(parent.id) else {
            fail("FAIL: berth task ls --json did not list \(fixture.task.id) containing parent \(parent.id)")
        }

        guard task.sessionIDs.contains(child.id) else {
            fail("FAIL: child \(child.id) is missing from the parent's task \(task.id)")
        }

        print("PASS berth task ls --json lists both sessions in \(task.name) (\(task.id))")
        store.isTerminating = true
        ProcessAncestry.hangUpDescendants()
        exit(0)
    }
}

private struct SnapshotControlTaskList: Decodable {
    struct Entry: Decodable {
        struct Member: Decodable {
            let sessionID: String?
            let sessionId: String?
            let session: String?
            let id: String?
        }

        let id: String
        let name: String
        let members: [Member]?
        let sessions: [Member]?

        var sessionIDs: [String] {
            (members ?? sessions ?? []).compactMap { $0.sessionID ?? $0.sessionId ?? $0.session ?? $0.id }
        }
    }

    let tasks: [Entry]
}
#endif
