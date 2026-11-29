#if DEBUG
import AppKit
import BerthCore

extension Snapshot {
    static let simulatorFixtures: [SessionSummary]? = {
        guard UserDefaults.standard.bool(forKey: "snapshotSimulator") else { return nil }

        let folder = NSTemporaryDirectory() + "berth-simulator"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        return [SessionSummary(id: "fixture-simulator", cwd: folder, title: "Add the onboarding screen", lastActivity: .now)]
    }()

    private static let simulatorTypePrefix = "com.apple.CoreSimulator.SimDeviceType."
    private static let simulatorFixtureDevices = [
        (kind: "iphone", udid: "A1B2C3D4-0001-4000-8000-000000000001", name: "iPhone 17 Pro", type: "iPhone-17-Pro", frame: CGSize(width: 402, height: 874)),
        (kind: "air", udid: "A1B2C3D4-0002-4000-8000-000000000002", name: "iPhone Air", type: "iPhone-Air", frame: CGSize(width: 420, height: 912)),
        (kind: "ipad", udid: "A1B2C3D4-0003-4000-8000-000000000003", name: "iPad Pro 13-inch (M5)", type: "iPad-Pro-13-inch-M5-12GB", frame: CGSize(width: 1032, height: 1376)),
        (kind: "duo", udid: "A1B2C3D4-0005-4000-8000-000000000005", name: "iPhone Duo", type: "iPhone-Duo", frame: CGSize(width: 1398, height: 2034)),
        (kind: "old", udid: "A1B2C3D4-0004-4000-8000-000000000004", name: "iPhone 16e", type: "iPhone-16e", frame: CGSize(width: 390, height: 844)),
    ]
    private static var simulatorSelected: (kind: String, udid: String, name: String, type: String, frame: CGSize) {
        let kind = UserDefaults.standard.string(forKey: "snapshotSimulatorDevice") ?? "iphone"
        return simulatorFixtureDevices.first { $0.kind == kind } ?? simulatorFixtureDevices[0]
    }

    static func captureSimulator(store: Store) async {
        guard let session = simulatorFixtures?.first else { return }

        let defaults = UserDefaults.standard
        let state = defaults.string(forKey: "snapshotSimulatorState") ?? "booted"
        let masks = defaults.string(forKey: "snapshotSimulatorMasks").map { URL(filePath: $0) }
        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments[SimulatorSettings.enabledKey] = true
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)

        let selectedState = ["shutdown": "Shutdown", "booting": "Booting"][state] ?? "Booted"
        let model = store.simulator
        await model.detect()
        let listing = Data(simulatorDevicesJSON(selectedState: selectedState).utf8)
        SimctlRunner.stub = { arguments in
            if arguments.starts(with: ["simctl", "list", "devicetypes"]) { return realSimctl(arguments) }
            if let masks, arguments.count == 6, arguments.starts(with: ["simctl", "io"]), arguments[3] == "screenshot",
               let name = ["--mask=black": "black.png", "--mask=ignored": "ignored.png"][arguments[4]] {
                let destination = URL(filePath: arguments[5])
                return (try? FileManager.default.copyItem(at: masks.appending(path: name), to: destination)) != nil ? "" : nil
            }

            return arguments.starts(with: ["simctl", "list", "devices"]) ? String(decoding: listing, as: UTF8.self) : nil
        }
        model.installStub()
        await model.refresh()

        let parent = UUID()
        store.openShell(cwd: session.cwd, id: parent)
        store.tabs = store.tabs.map { $0.id == parent ? Tab(id: parent, kind: .claude, cwd: session.cwd, sessionID: session.id, terminal: $0.terminal) : $0 }
        store.activate(.tab(parent))
        if state != "none" { model.pick(udid: simulatorSelected.udid, for: session.id) }
        if state == "booted", let frame = simulatorFrame() { model.frames.push(frame) }
        store.showSimulatorPane()
        try? await Task.sleep(for: .seconds(1.5))
        print("simulator snapshot \(state): \(model.devices.count) devices, pane \(store.shownPane?.rawValue ?? "hidden"), AXe \(model.hasAXe)")
    }

    private static func simulatorDevicesJSON(selectedState: String) -> String {
        let entries = simulatorFixtureDevices.map { device in
            ["udid": device.udid, "name": device.name, "state": device.udid == simulatorSelected.udid ? selectedState : "Shutdown", "isAvailable": true, "deviceTypeIdentifier": simulatorTypePrefix + device.type] as [String: Any]
        }
        let devices = ["com.apple.CoreSimulator.SimRuntime.iOS-27-2": entries]
        let data = try? JSONSerialization.data(withJSONObject: ["devices": devices])
        return String(decoding: data ?? Data(), as: UTF8.self)
    }

    private nonisolated static func realSimctl(_ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/xcrun")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return nil }

        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: output, as: UTF8.self)
    }

    private static func simulatorFrame() -> CGImage? {
        let size = simulatorSelected.frame
        let fixture = UserDefaults.standard.string(forKey: "snapshotSimulatorFrame").flatMap { NSImage(contentsOfFile: $0) }
        let image = fixture ?? NSImage(size: size, flipped: false) { rect in
            NSGradient(colors: [.systemIndigo, .systemPink, .systemOrange])?.draw(in: rect, angle: 65)
            return true
        }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}
#endif
