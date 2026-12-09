#if DEBUG
import AppKit
import BerthCore
import Foundation

extension Snapshot {
    static func captureControlSimulatorLifecycle(store: Store) async {
        let defaults = UserDefaults.standard
        let realHome = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) }
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], home != realHome, !store.persistsTabs,
              defaults.bool(forKey: ControlService.enabledKey), let tool = ControlService.cliTool, let bystander = defaults.string(forKey: "snapshotSimulatorUDID")
        else { fail("-snapshotControlSimulatorLifecycle needs a temporary CFFIXED_USER_HOME, -controlEnabled YES, -snapshotSimulatorUDID (a device it must leave booted) and the embedded berth-cli") }

        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments[SimulatorSettings.enabledKey] = true
        arguments[BrowserAccess.Subject.simulator.policyKey] = AgentBrowserPolicy.ask.rawValue
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)

        store.control.update()
        let folder = FileManager.default.temporaryDirectory.appending(path: "berth-control-simulator-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let session = UUID()
        let caller = UUID()
        store.openShell(cwd: folder.path, command: "exec cat", id: session)
        store.tabs.replaceAll(store.tabs.map { $0.id == session ? Tab(id: session, kind: .claude, cwd: folder.path, sessionID: session.uuidString, terminal: $0.terminal) : $0 })
        store.openShell(cwd: folder.path, command: "exec cat", id: caller, parent: session)
        let environment = store.control.environment(for: caller)
        guard !environment.isEmpty else { fail(store.control.failure ?? "simulator control socket unavailable") }

        let model = store.simulator
        await model.detect()
        await model.refresh()
        guard model.devices.contains(where: { $0.udid == bystander }), model.devices.first(where: { $0.udid == bystander })?.isBooted == true else {
            fail("the bystander simulator \(bystander) must exist and be booted")
        }

        let key = session.uuidString
        model.access.decide(.allowed, for: key)
        let report = SimulatorProbeReport()

        func sim(_ arguments: String...) async -> (status: Int32, output: String) {
            let result = await runControlCLI(tool, arguments: ["sim"] + arguments, environment: environment)
            print("sim \(arguments.joined(separator: " ")) [\(result.status)] \(result.output.prefix(200).replacing("\n", with: " | "))")
            return result
        }

        func listed() async -> [SimulatorDevice] {
            let result = await SimctlRunner.run(arguments: ["simctl", "list", "devices", "--json"])
            return SimulatorCatalog.devices(from: Data(result.output.utf8))
        }

        func state(of udid: String, waiting target: String) async -> String? {
            for _ in 0..<20 {
                let current = await listed().first { $0.udid == udid }?.state
                if current == target || current == nil { return current }

                try? await Task.sleep(for: .seconds(1))
            }
            return await listed().first { $0.udid == udid }?.state
        }

        func exercise(udid: String) async {
            let devices = await sim("devices", "--json")
            let sessionDevice = (try? JSONDecoder().decode(ControlResponse.self, from: Data(devices.output.utf8)))?.devices?.first(where: \.isSession)
            report.check("devices marks the session device", devices.status == 0 && sessionDevice?.id == udid && sessionDevice?.state == "Booted", devices.output)

            let home = await sim("button", "home")
            report.check("button home", home.status == 0, home.output)

            var outline = await sim("snapshot")
            for _ in 0..<3 where outline.status != 0 {
                try? await Task.sleep(for: .seconds(5))
                outline = await sim("snapshot")
            }
            let size = outline.output.firstMatch(of: /\) (?<w>[0-9]+)x(?<h>[0-9]+)/)
            if let size, let width = Int(size.w), let height = Int(size.h) {
                let swipe = await sim("swipe", String(width / 2), String(height - 20), String(width / 2), String(height / 2))
                report.check("swipe up from the bottom centre", swipe.status == 0, swipe.output)
            } else {
                report.check("swipe up from the bottom centre", false, "no screen size in the outline: \(outline.output.prefix(120))")
            }

            let shotURL = folder.appending(path: "lifecycle.png")
            let shot = await sim("screenshot", "--out", shotURL.path)
            let png = try? Data(contentsOf: shotURL)
            report.check("screenshot", shot.status == 0 && png?.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]) && (png?.count ?? 0) > 0, shot.output)

            if let app = UserDefaults.standard.string(forKey: "snapshotSimulatorApp"), FileManager.default.fileExists(atPath: app) {
                let installed = await sim("install", app)
                report.check("install", installed.status == 0, installed.output)
            } else {
                report.skip("install", "pass -snapshotSimulatorApp with a built simulator .app")
            }

            model.shutDownBootedByBerth()
            let afterQuit = await state(of: udid, waiting: "Shutdown")
            let bystanderState = await listed().first { $0.udid == bystander }?.state
            report.check("quit shutdown stops the Berth device and spares the other", afterQuit == "Shutdown" && bystanderState == "Booted", "created \(afterQuit ?? "missing"), other \(bystanderState ?? "missing")")

            let again = await sim("boot")
            report.check("boot again reuses the session device", again.status == 0 && again.output.contains(udid), again.output)

            let down = await sim("shutdown")
            let downState = await state(of: udid, waiting: "Shutdown")
            report.check("shutdown", down.status == 0 && downState == "Shutdown", "\(down.output) \(downState ?? "missing")")

            let deleted = await sim("delete")
            let remaining = await listed().contains { $0.udid == udid }
            report.check("delete removes the created device", deleted.status == 0 && !remaining, deleted.output)
        }

        let booted = await sim("boot")
        let created = booted.output.firstMatch(of: /Booted (?<name>.+) \((?<udid>[0-9A-F-]{36})\)/)
        let createdName = SimulatorOwnership.newDeviceName(session: key)
        report.check("boot creates and boots a Berth device", booted.status == 0 && created.map { String($0.name) == createdName } == true, booted.output)

        let found = await listed().first { $0.name == createdName }?.udid
        let udid = created.map { String($0.udid) } ?? found
        if let udid, udid != bystander {
            print("created device \(udid)")
            await exercise(udid: udid)
            _ = await SimctlRunner.run(arguments: ["simctl", "shutdown", udid])
            _ = await SimctlRunner.run(arguments: ["simctl", "delete", udid])
            let remaining = await listed().contains { $0.udid == udid }
            report.check("cleanup deleted the created device", !remaining, udid)
        } else {
            report.check("created device found", false, "no Berth device after boot")
        }

        let bystanderState = await listed().first { $0.udid == bystander }?.state
        report.check("the other device is still Booted at the end", bystanderState == "Booted", bystanderState ?? "missing")

        store.isTerminating = true
        ProcessAncestry.hangUpDescendants()
        exit(report.failures == 0 ? 0 : 1)
    }
}
#endif
