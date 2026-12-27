#if DEBUG
import AppKit
import BerthCore
import Foundation

final class SimulatorProbeReport {
    private(set) var failures = 0

    func check(_ name: String, _ passed: Bool, _ reason: @autoclosure () -> String = "") {
        print(passed ? "PASS \(name)" : "FAIL \(name): \(reason())")
        if !passed { failures += 1 }
    }

    func skip(_ name: String, _ reason: String) {
        print("SKIP \(name): \(reason)")
    }
}

extension Snapshot {
    static func captureControlSimulator(store: Store) async {
        let defaults = UserDefaults.standard
        let realHome = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) }
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], home != realHome, !store.persistsTabs,
              defaults.bool(forKey: ControlService.enabledKey), let tool = ControlService.cliTool, let udid = defaults.string(forKey: "snapshotSimulatorUDID")
        else { fail("-snapshotControlSimulator needs a temporary CFFIXED_USER_HOME, -controlEnabled YES, -snapshotSimulatorUDID and the embedded berth-cli") }

        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments[SimulatorSettings.enabledKey] = true
        arguments[BrowserAccess.Subject.simulator.policyKey] = AgentBrowserPolicy.ask.rawValue
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)

        store.control.update()
        let folder = FileManager.default.temporaryDirectory.appending(path: "berth-control-simulator-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        func makeSession() -> (key: String, environment: [String: String]) {
            let session = UUID()
            let caller = UUID()
            store.openShell(cwd: folder.path, command: "exec cat", id: session)
            store.tabs.replaceAll(store.tabs.map { $0.id == session ? Tab(id: session, kind: .claude, cwd: folder.path, sessionID: session.uuidString, terminal: $0.terminal) : $0 })
            store.openShell(cwd: folder.path, command: "exec cat", id: caller, parent: session)
            return (session.uuidString, store.control.environment(for: caller))
        }

        let main = makeSession()
        let other = makeSession()
        let outsider = UUID()
        store.openShell(cwd: folder.path, command: "exec cat", id: outsider)
        guard !main.environment.isEmpty else { fail(store.control.failure ?? "simulator control socket unavailable") }

        let model = store.simulator
        await model.detect()
        await model.refresh()
        guard model.devices.contains(where: { $0.udid == udid }) else { fail("simulator \(udid) is not in simctl's list") }

        model.pick(udid: udid, for: main.key)
        model.access.decide(.allowed, for: main.key)
        let report = SimulatorProbeReport()

        func sim(_ arguments: String..., environment: [String: String]? = nil) async -> (status: Int32, output: String) {
            let result = await runControlCLI(tool, arguments: ["sim"] + arguments, environment: environment ?? main.environment)
            print("sim \(arguments.joined(separator: " ")) [\(result.status)] \(result.output.prefix(160).replacing("\n", with: " | "))")
            return result
        }

        let sink = SimulatorFrameSink()
        let stream = SimulatorStream()
        let streamStart = ContinuousClock.now
        let streaming = model.axePath.map { path in Task { await stream.run(executable: path, udid: udid, sink: sink) } }

        let devices = await sim("devices")
        report.check("devices", devices.status == 0 && devices.output.contains("* \(udid)"), devices.output)

        let screenshotURL = folder.appending(path: "screenshot.png")
        let screenshot = await sim("screenshot", "--out", screenshotURL.path)
        let png = try? Data(contentsOf: screenshotURL)
        report.check("screenshot", screenshot.status == 0 && screenshot.output == screenshotURL.path && png?.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]) && (png?.count ?? 0) > 0, screenshot.output)

        _ = await SimctlRunner.run(arguments: ["simctl", "terminate", udid, "com.apple.Preferences"])
        let launched = await sim("launch", "com.apple.Preferences")
        report.check("launch", launched.status == 0, launched.output)

        for look in ["dark", "light"] {
            let changed = await sim("appearance", look)
            let current = await SimctlRunner.run(arguments: ["simctl", "ui", udid, "appearance"])
            report.check("appearance \(look)", changed.status == 0 && current.output.trimmingCharacters(in: .whitespacesAndNewlines) == look, "\(changed.output) now \(current.output)")
        }

        func settledOutline() async -> String {
            try? await Task.sleep(for: .seconds(1.5))
            return await sim("snapshot").output
        }

        var root = await settledOutline()
        report.check("snapshot", root.contains("Application"), root)

        if root.contains("id=BackButton") {
            _ = await sim("tap", "--id", "BackButton")
            root = await settledOutline()
        }
        let rows = root.matches(of: /Button "(?<label>[^"]+)" id=com\.apple\.settings\./).map { String($0.label) }
        let label = rows.first { name in !name.contains("Apple Account") && root.components(separatedBy: #"Button "\#(name)""#).count == 2 }
        if let label {
            let tapped = await sim("tap", "--label", label)
            let detail = await settledOutline()
            report.check("tap --label \(label)", tapped.status == 0 && detail != root, tapped.output)
            if detail.contains("id=BackButton") { _ = await sim("tap", "--id", "BackButton") }
        } else {
            report.skip("tap --label", "no uniquely labelled Settings row on screen")
        }

        let screen = await settledOutline()
        let field = screen.split(separator: "\n").first { $0.contains("TextField") }
        if let field, let point = field.firstMatch(of: /\((?<x>[0-9.]+), (?<y>[0-9.]+)\)/) {
            let focused = await sim("tap", String(point.x), String(point.y))
            try? await Task.sleep(for: .seconds(1))
            let typed = await sim("type", "wifi")
            let result = await settledOutline()
            report.check("tap x y then type", focused.status == 0 && typed.status == 0 && result.split(separator: "\n").contains { $0.contains("TextField") && $0.lowercased().contains("value=wifi") }, "\(focused.output) \(typed.output)")
        } else {
            report.skip("type", "the Settings outline has no text field on this screen")
        }

        let unfolded = await sim("hinge", "open")
        if unfolded.output.contains("no hinge") {
            report.skip("hinge", "the device does not fold")
        } else {
            let innerURL = folder.appending(path: "inner.png")
            _ = await sim("screenshot", "--out", innerURL.path)
            let folded = await sim("hinge", "closed")
            let outerURL = folder.appending(path: "outer.png")
            _ = await sim("screenshot", "--out", outerURL.path)
            let sizes = [innerURL, outerURL].map { NSImageRep(contentsOf: $0).map { "\($0.pixelsWide)x\($0.pixelsHigh)" } ?? "none" }
            report.check("hinge", unfolded.status == 0 && folded.status == 0 && !sizes.contains("none") && sizes[0] != sizes[1], "\(unfolded.output) \(folded.output) \(sizes)")
        }

        let opened = await sim("openurl", "https://example.com")
        report.check("openurl", opened.status == 0, opened.output)

        let log = await sim("log", "--last", "1m")
        report.check("log", log.status == 0 && !log.output.isEmpty, log.output)

        let unknown = await sim("boot", "No Such Device 4711")
        report.check("boot unknown device is refused", unknown.status == 1 && unknown.output.contains(udid), unknown.output)

        let deletion = await sim("delete")
        await model.refresh()
        report.check("delete of a picked device is refused", deletion.status == 1 && deletion.output.contains("only deletes simulators it created") && model.devices.contains { $0.udid == udid }, deletion.output)

        model.access.decide(.denied, for: other.key)
        let denied = await sim("devices", environment: other.environment)
        report.check("denied access", denied.status == 1 && denied.output.contains("Simulator access was denied for this session"), denied.output)

        model.access.decide(.allowed, for: other.key)
        let foreign = await sim("screenshot", "--out", folder.appending(path: "foreign.png").path, environment: other.environment)
        report.check("another session cannot use the device", foreign.status == 1 && foreign.output.contains("no simulator"), foreign.output)

        let unparented = await sim("devices", environment: store.control.environment(for: outsider))
        report.check("shell without an agent parent", unparented.status == 1 && unparented.output.contains("Only an agent session tab"), unparented.output)

        if let streaming {
            try? await Task.sleep(until: streamStart.advanced(by: .seconds(6)), clock: .continuous)
            streaming.cancel()
            let reason = await streaming.value
            try? await Task.sleep(for: .seconds(1.5))
            let leftover = await runControlCLI(URL(filePath: "/usr/bin/pgrep"), arguments: ["-f", "stream-video --udid \(udid)"], environment: [:])
            print("stream frames received \(stream.received), decoded unique \(stream.decoded), ended \(reason ?? "cancelled"), last frame \(sink.latest.map { "\($0.width)x\($0.height)" } ?? "none")")
            report.check("stream decodes frames", stream.decoded > 0 && reason == nil, "received \(stream.received) decoded \(stream.decoded) reason \(reason ?? "none")")
            report.check("stream process is gone after cancel", leftover.status == 1, leftover.output)
        } else {
            report.skip("stream", "AXe is not installed")
        }

        store.isTerminating = true
        ProcessAncestry.hangUpDescendants()
        exit(report.failures == 0 ? 0 : 1)
    }
}
#endif
