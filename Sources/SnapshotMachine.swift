#if DEBUG
import AppKit
import BerthCore
import Foundation
import GhosttyTerminal
import WebKit

extension Snapshot {
    /// `server` shares the sessions of its temporary home, `client` opens them as another Mac would.
    static func captureMachine(role: String, store: Store, window: NSWindow, output: URL) async -> Never {
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil, let token = UserDefaults.standard.string(forKey: RemoteServer.tokenKey) else { fail("-snapshotMachine needs CFFIXED_USER_HOME and -remoteToken") }
        guard role == "client" else {
            launchCommandOverride = "/bin/sh -c 'echo agent-marker; exec cat'"
            store.remote.update()
            store.openShell(cwd: NSHomeDirectory(), command: "echo shell-marker; exec cat")
            if machineReview != nil {
                await makeMachineReviewFixture(store)
            } else {
                do { try SnapshotDevServer.start() } catch { fail("no dev server: \(error)") }
                Task { await openAgentPage(store: store) }
            }
            store.fakeLiveSessions = store.activeSessions.filter { $0.title != "On both Macs" }.map { LiveSession(pid: 0, sessionId: $0.id, cwd: $0.cwd, status: "idle") }
            store.fakeLiveLines = Dictionary(store.fakeLiveSessions.map { ($0.sessionId, .doing("Checking the tides")) }) { first, _ in first }
            store.liveLines = store.fakeLiveLines
            store.refreshLive()
            print("machine server listening on \(RemoteServer.port), failure \(store.remote.failure ?? "none")")
            fflush(stdout)
            for _ in 0..<120 where !FileManager.default.fileExists(atPath: NSHomeDirectory() + "/stop") { try? await Task.sleep(for: .seconds(1)) }
            if machineReview != nil {
                for socket in store.tabs.compactMap({ store.hostSocket(of: $0.id) }) { SessionHost.hangUp(socketPath: socket) }
                exit(0)
            }
            print("machine server ends with \(store.tabs.count) tabs, flagged \(store.flaggedIDs.count), pinned \(store.pinnedIDs.count)")
            await finish(store)
        }

        func screen() -> String { store.tabs.first { $0.id == store.selectedTabID }?.remote?.session.readViewportText() ?? "" }
        func check(_ label: String, within seconds: Double = 15, _ condition: () async -> Bool) async {
            let deadline = Date.now.addingTimeInterval(seconds)
            while await !condition(), Date.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
            guard await condition() else { fail("machine \(label) FAIL, connection \(store.machines.connections.first.map { "\($0.state), \($0.sessions.count) sessions, \($0.tabs.count) tabs" } ?? "none"), problem \(store.tabs.first { $0.id == store.selectedTabID }?.remote?.problem ?? "none"), page \(store.browser.shownTab.map { "\($0.loadedWebView?.url?.absoluteString ?? "none"), loading \($0.isLoading), \($0.loadError?.explanation ?? "no error")" } ?? "none"), screen \(screen().debugDescription)") }

            print("machine \(label) PASS")
        }

        guard let url = URL(string: "ws://127.0.0.1:\(RemoteServer.port)") else { fail("no address") }

        store.machines.connect(to: Machine(id: UUID(), name: "Mac mini", url: url)) { token }
        guard let connection = store.machines.connections.first else { fail("no connection") }

        await check("connects") { connection.state == .connected }
        await check("lists its sessions") { store.activeSessions.contains { MachinePath.isElsewhere($0.cwd) } }
        guard let session = store.activeSessions.first(where: { MachinePath.isElsewhere($0.cwd) }) else { fail("no session") }

        print("session \(session.title), \(MachinePath.display(session.cwd))")
        await check("says what it is doing") { store.liveLines[session.id] == .doing("Checking the tides") }
        await check("lists its terminals") { store.terminals.contains { $0.remote != nil } }
        store.pin(session.id)
        await check("shares a pin") { connection.marks[session.id]?.isPinned == true }

        store.activate(.session(session.id))
        await check("opens the session") { screen().contains("agent-marker") }
        store.tabs.first { $0.id == store.selectedTabID }?.terminal.paste(text: "typed-from-afar")
        await check("types into it") { screen().contains("typed-from-afar") }
        if machineReview != nil {
            await checkMachineReview(store: store, connection: connection, window: window, output: output) { await check($0, $1) }
            await finish(store)
        }

        let file = URL.temporaryDirectory.appending(path: "machine note.txt")
        try? Data("copied".utf8).write(to: file)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("berth-snapshot-machine"))
        pasteboard.clearContents()
        pasteboard.writeObjects([file as NSURL])
        _ = store.tabs.first { $0.id == store.selectedTabID }?.remote?.pasteFiles(from: pasteboard)
        await check("copies a file") { screen().replacing("\n", with: "").contains("machine-note.txt") }
        if store.isConversationEnabled { await checkConversation(of: session, on: connection, store: store, screen: screen) { await check($0, within: $1, $2) } }
        if let image = image(of: window), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) { try? png.write(to: output) }
        store.setConversation(false)

        store.newTerminal()
        await check("starts a terminal there") { store.tabs.first { $0.id == store.selectedTabID }?.kind == .shell && !screen().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let shell = store.selectedTabID
        print("terminal folder \(store.currentCwd)")
        connection.connect()
        await check("reconnects") { connection.state == .connected }
        try? await Task.sleep(for: .seconds(1))
        store.tabs.first { $0.id == shell }?.terminal.paste(text: "back-again")
        await check("shows the terminal again") { screen().contains("back-again") }
        connection.disconnect()
        let lost = await store.submit("lost", files: [], to: session.id)
        await check("refuses a message while disconnected") { if case .refused = lost { true } else { false } }
        store.flag(session.id)
        store.newTerminal()
        let offline = store.selectedTabID
        try? await Task.sleep(for: .seconds(1))
        connection.connect()
        await check("shares what changed while disconnected") { connection.isReady && connection.marks[session.id]?.isFlagged == true && store.marks(of: session.id).isFlagged }
        await check("starts a terminal asked for while disconnected") { store.tabs.contains { $0.id == offline && $0.remote?.session.readViewportText()?.contains(/\S/) == true } && connection.tabs.contains { $0.id == offline } }
        if let offline { store.close(offline) }
        await check("lists a session both Macs have once, as its own") { store.activeSessions.filter { $0.title == "On both Macs" }.map { MachinePath.isElsewhere($0.cwd) } == [false] }
        if let shell { store.close(shell) }
        try? await Task.sleep(for: .seconds(2))
        connection.connect()
        await check("ends the terminal there") { connection.state == .connected && connection.tabs.count == 2 }
        await checkMachineBrowser(store: store, session: session.id, connection: connection) { await check($0, $1) }
        await checkMachineAgent(store: store, session: session.id, connection: connection) { await check($0, $1) }
        await finish(store)
    }

    private static func checkConversation(of session: SessionSummary, on connection: MachineConnection, store: Store, screen: @escaping () -> String, check: (String, Double, () -> Bool) async -> Void) async {
        store.setConversation(true)
        guard let tab = store.sessionTab, let home = connection.home.flatMap({ MachinePath.split($0)?.path }), let folder = MachinePath.split(session.cwd)?.path else { fail("no session tab") }

        func text() -> String { store.conversationModels[tab.id]?.turns.flatMap { [$0.prompt?.text ?? ""] + $0.parts.map { if case let .reply(entry) = $0 { entry.text } else { "" } } }.joined(separator: "\n") ?? "" }
        await check("shows the conversation", 15) { text().contains("The charts are tidy.") }
        guard let model = store.conversationModels[tab.id] else { fail("no conversation") }

        let transcript = URL(filePath: "\(home)/.claude/projects/\(folder.replacing("/", with: "-"))/\(session.id).jsonl")
        if let handle = try? FileHandle(forWritingTo: transcript), (try? handle.seekToEnd()) != nil {
            try? handle.write(contentsOf: Data((#"{"type":"assistant","uuid":"later","timestamp":"\#(Date.now.formatted(.iso8601))","message":{"id":"later","role":"assistant","content":[{"type":"text","text":"Written while watched."}]}}"# + "\n").utf8))
        }
        await check("follows the conversation", 15) { text().contains("Written while watched.") }

        let output = await model.toolOutput(of: "tool-1")?.text
        await check("reads a tool’s whole output", 1) { output?.contains("line 900") == true }
        let image = await model.promptImage(entryID: "prompt-1", index: 0)
        await check("reads an image from a prompt", 1) { image != nil }
        model.openAgent(agentID: "tides", toolUseID: nil)
        await check("opens a subagent", 15) { model.openSubagent?.turns.isEmpty == false }
        model.openSubagent = nil
        let commands: [SlashCommand] = await connection.ask(.commands(folder: folder, agent: .claude), of: "") ?? []
        await check("lists its slash commands", 1) { commands.contains { $0.name == "/tidy" } }
        let files: [String] = await connection.ask(.files(folder: folder), of: "") ?? []
        await check("completes its files", 1) { files.contains("tides.txt") }
        await check("knows which mentioned files are there", 1) {
            let mentions = model.turns.first?.prompt.map { PromptMentions.resolve($0.text, folder: session.cwd, reported: $0.mentions).occurrences.map(\.mention.exists) }
            return mentions == [true, false]
        }

        let picture = URL.temporaryDirectory.appending(path: "machine-picture.png")
        try? NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.representation(using: .png, properties: [:])?.write(to: picture)
        model.append([picture])
        model.setText(model.draft.text + "sent-from-afar")
        await model.send()
        await check("sends a message with an image", 15) { screen().contains("sent-from-afar") && screen().replacing("\n", with: "").contains("machine-picture.png") && model.notice == nil }
    }

    private static func finish(_ store: Store) async -> Never {
        for tab in store.tabs where tab.remote == nil { store.close(tab.id) }
        try? await Task.sleep(for: .seconds(3))
        store.isTerminating = true
        ProcessAncestry.hangUpDescendants()
        exit(0)
    }
}
#endif
