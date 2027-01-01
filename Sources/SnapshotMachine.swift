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
            launchCommandOverride = machineMove == nil ? "/bin/sh -c 'echo agent-marker; exec cat'" : nil
            store.remote.update()
            store.openShell(cwd: NSHomeDirectory(), command: "echo shell-marker; exec cat")
            if machineReview != nil {
                await makeMachineReviewFixture(store)
            } else {
                do { try SnapshotDevServer.start() } catch { fail("no dev server: \(error)") }
                Task { await openAgentPage(store: store) }
            }
            store.fakeLiveSessions = store.activeSessions.filter { machineMove == nil && $0.title != "On both Macs" }.map { LiveSession(pid: 0, sessionId: $0.id, cwd: $0.cwd, status: "idle", turnError: "The tide server is unreachable") }
            store.fakeLiveLines = Dictionary(store.fakeLiveSessions.map { ($0.sessionId, .doing("Checking the tides")) }) { first, _ in first }
            store.liveLines = store.fakeLiveLines
            store.refreshLive()
            print("machine server listening on \(RemoteServer.port), failure \(store.remote.failure ?? "none")")
            fflush(stdout)
            let own = store.localSimulator
            Task {
                guard UserDefaults.standard.bool(forKey: SimulatorSettings.enabledKey) else { return }

                while store.sessionsByID.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
                let session = store.sessionsByID.values.first
                let denial = await own.access.authorize(key: session?.id ?? "", title: session?.title ?? "", session: session, folder: session?.cwd ?? "", url: nil)
                print("machine server simulator access \(denial ?? "allowed")")
            }
            let udid = UserDefaults.standard.string(forKey: "snapshotSimulatorUDID")
            if let udid {
                await own.refresh()
                Task { await own.showLive(of: udid, scale: .fit) }
            }
            var showsOwn = false
            for _ in 0..<600 where !FileManager.default.fileExists(atPath: NSHomeDirectory() + "/stop") {
                try? await Task.sleep(for: .seconds(1))
                guard showsOwn != (own.frames.surface != nil) else { continue }

                showsOwn.toggle()
                print("machine server \(showsOwn ? "shows" : "lost") the simulator in its own pane")
            }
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
        if let machineMove {
            await checkMachineMove(of: machineMove, store: store, connection: connection) { await check($0, within: $1, $2) }
            await finish(store)
        }
        await check("lists its sessions") { store.activeSessions.contains { MachinePath.isElsewhere($0.cwd) } }
        guard let session = store.activeSessions.first(where: { MachinePath.isElsewhere($0.cwd) }) else { fail("no session") }

        print("session \(session.title), \(MachinePath.display(session.cwd))")
        await check("says what it is doing") { store.liveLines[session.id] == .doing("Checking the tides") }
        await check("says why its turn failed") { store.liveBySession[session.id]?.turnError == "The tide server is unreachable" }
        await check("lists its terminals") { store.terminals.contains { $0.remote != nil } }
        store.pin(session.id)
        await check("shares a pin") { connection.marks[session.id]?.isPinned == true }

        store.activate(.session(session.id))
        await check("opens the session") { screen().contains("agent-marker") }
        if let udid = UserDefaults.standard.string(forKey: "snapshotSimulatorUDID") {
            await probeSimulator(udid, on: connection, session: session.id, store: store, window: window, output: output) { await check($0, within: 30, $1) }
            await finish(store)
        }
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
        connection.disconnect()
        store.archive(session.id)
        connection.connect()
        await check("ends a session marked done while disconnected") { connection.isReady && !connection.tabs.contains { $0.sessionID == session.id } }
        await finish(store)
    }

    private static func probeSimulator(_ udid: String, on connection: MachineConnection, session: String, store: Store, window: NSWindow, output: URL, check: (String, () -> Bool) async -> Void) async {
        let model = connection.simulator
        let access = store.localSimulator.access
        await check("asks for its agent’s simulator access") { access.requests.first.map { MachinePath.isElsewhere($0.folder) && $0.session?.id == session } == true }
        try? await Task.sleep(for: .milliseconds(500))
        if let image = image(of: window), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) { try? png.write(to: output.deletingPathExtension().appendingPathExtension("access.png")) }
        if let request = access.requests.first { access.resolve(request, with: .allowed) }
        await check("lists its simulators") { store.isSimulatorAvailable && store.simulator === model && model.devices.contains { $0.udid == udid && $0.isBooted } }
        guard let device = model.devices.first(where: { $0.udid == udid }) else { fail("no simulator") }

        let helpers = { await SimctlRunner.run(executable: "/usr/bin/pgrep", arguments: ["-f", "berth-simhelper --udid \(udid)"]).output.split(separator: "\n").count }
        let waitForHelpers = { (count: Int) async -> Bool in
            for _ in 0..<50 where await helpers() != count { try? await Task.sleep(for: .milliseconds(100)) }
            return await helpers() == count
        }
        // An offscreen window counts as covered, which hides the live view.
        let show = { (isVisible: Bool) in (model.frames.view as? SimulatorScreen.ScreenView)?.onVisibilityChange(isVisible) }
        let own = await helpers()
        model.pick(udid: udid, for: session)
        store.showSimulatorPane()
        await check("shows the Simulator pane") { store.shownPane == .simulator && model.frames.view != nil }
        await check("shows the simulator’s screen") { show(true); return model.frames.surface != nil && model.hasActiveHelper }
        // The first frame brings in the device frame and with it a new screen view.
        try? await Task.sleep(for: .seconds(1))
        await check("keeps showing it") { show(true); return model.hasActiveHelper }
        let isSharing = await waitForHelpers(1)
        await check("runs one helper") { isSharing }
        await check("shows its device frame") { model.chrome(for: device, aspect: model.frames.aspect)?.bezel != nil }

        let isMapped = await probeSimulatorMapping(model: model, device: device)
        await check("taps where it is clicked at every scale") { isMapped }

        let shot = URL.temporaryDirectory.appending(path: "machine-screen.png")
        try? await Task.sleep(for: .seconds(3))
        let saved = await model.writeScreenshot(of: udid, to: shot.path)
        let difference = zip(samples(CIImage(contentsOf: shot)), samples(model.frames.surface.map { CIImage(ioSurface: $0) })).map { abs(Double($0) - Double($1)) }
        let average = difference.reduce(0, +) / Double(max(difference.count, 1))
        print("colours differ by \(average.formatted(.number.precision(.fractionLength(2)))) of 255")
        await check("saves a screenshot with the same colours as its screen") { saved == .success(shot.path) && !difference.isEmpty && average < 3 }
        // Display links don't run for an offscreen window.
        (model.frames.view as? SimulatorScreen.ScreenView)?.screenLayer.contents = model.frames.surface
        try? await Task.sleep(for: .milliseconds(500))
        if let image = image(of: window), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) { try? png.write(to: output) }

        let appearance = { await SimctlRunner.run(arguments: ["simctl", "ui", udid, "appearance"]).output }
        let before = await appearance()
        await model.toggleAppearance(of: udid)
        let isToggled = await appearance() != before
        await model.toggleAppearance(of: udid)
        await check("switches its appearance") { isToggled && model.errorMessage == nil }

        show(false)
        let isStopped = await waitForHelpers(own)
        await check("stops the video when hidden") { isStopped && !model.hasActiveHelper }
        await check("shows the screen again") { show(true); return model.hasActiveHelper }
        connection.disconnect()
        let isReleased = await waitForHelpers(own)
        await check("stops the video when the connection is lost") { isReleased && !model.hasActiveHelper }
        connection.connect()
        await check("shows the screen after it reconnects") { model.hasActiveHelper && model.selectedDevice(for: session)?.udid == udid }

        let created = await model.createDevice(for: session)
        await check("creates a simulator") { created != nil && model.selectedDevice(for: session)?.udid == created }
        guard let created else { return }

        _ = await model.boot(udid: created, for: session)
        await check("is refused a boot over the other Mac’s limit") { model.capRefusal != nil && model.errorMessage == model.capRefusal?.message }
        model.clearCapRefusal()
        await model.delete(udid: created, for: session)
        await check("deletes it") { !model.devices.contains { $0.udid == created } && model.capRefusal == nil && model.errorMessage == nil }

        model.pick(udid: udid, for: session)
        await model.shutdown(udid: udid)
        await check("shuts it down") { model.devices.contains { $0.udid == udid && !$0.isBooted } && !model.hasActiveHelper }
        store.resetSimulatorPanes()
        let booted = await model.boot(udid: udid, for: session)
        if case let .failure(error) = booted { print("not booted: \(error.message)") }
        await check("boots it and shows the pane") { booted == .success(udid) && store.shownPane == .simulator }
        await check("shows the screen of the booted simulator") { show(true); return model.hasActiveHelper }
    }

    /// The middle of the screen in sRGB. A screenshot's corners are masked.
    private static func samples(_ image: CIImage?) -> [UInt8] {
        guard let image, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [] }

        let middle = image.extent.insetBy(dx: 0, dy: image.extent.height / 4)
        let width = Int(middle.width)
        let height = Int(middle.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        CIContext().render(image, toBitmap: &bytes, rowBytes: width * 4, bounds: middle, format: .RGBA8, colorSpace: space)
        return bytes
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

    private static func probeSimulatorMapping(model: SimulatorModel, device: SimulatorDevice) async -> Bool {
        let udid = device.udid
        let outline = { () async -> Data in
            guard case let .success(text) = await model.runAxe(udid: udid, arguments: ["describe-ui", "--udid", udid]) else { return Data() }

            return Data(text.utf8)
        }
        guard let points = model.screenSizes[udid], points.height > 0 else { fail("the helper reported no screen size") }

        await model.loadChrome(for: device)
        let display = model.chrome(for: device, aspect: points.width / points.height)?.display
        var passes = 0
        for scale in SimulatorScale.allCases {
            await model.sendHome(to: udid)
            try? await Task.sleep(for: .seconds(2))
            guard let target = await AXeOutline.frame(ofLabel: "Settings", in: outline()) else {
                print("MAP \(scale.rawValue) FAIL no Settings icon on the home screen")
                continue
            }

            let container = CGSize(width: 700, height: 500)
            let viewSize = display.flatMap { scale.screenSize(pixels: $0.pixelSize, points: $0.points, hdpi: $0.hdpi, macPointsPerInch: 110, backingScale: 2) } ?? container
            let factor = min(viewSize.width / points.width, viewSize.height / points.height)
            let origin = CGPoint(x: (viewSize.width - points.width * factor) / 2, y: (viewSize.height - points.height * factor) / 2)
            let click = CGPoint(x: origin.x + target.midX * factor, y: origin.y + target.midY * factor)
            _ = model.touch(.began, at: click, in: viewSize, device: udid)
            try? await Task.sleep(for: .milliseconds(80))
            _ = model.touch(.ended, at: click, in: viewSize, device: udid)
            try? await Task.sleep(for: .seconds(2.5))
            let opened = await AXeOutline.frame(ofLabel: "Calendar", in: outline()) == nil
            if opened { passes += 1 }
            print("MAP \(scale.rawValue) \(opened ? "PASS" : "FAIL") view \(Int(viewSize.width))x\(Int(viewSize.height)) click \(Int(click.x)),\(Int(click.y)) element \(target.midX),\(target.midY)")
        }
        await model.sendHome(to: udid)
        return passes == SimulatorScale.allCases.count
    }
}
#endif
