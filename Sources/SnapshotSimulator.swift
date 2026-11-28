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

    private static let simulatorSelectedUDID = "A1B2C3D4-0001-4000-8000-000000000001"
    private static let simulatorRuntimes = [
        (id: "com.apple.CoreSimulator.SimRuntime.iOS-27-2", devices: [(simulatorSelectedUDID, "iPhone 17 Pro"), ("A1B2C3D4-0002-4000-8000-000000000002", "iPhone Air"), ("A1B2C3D4-0003-4000-8000-000000000003", "iPad Pro 13-inch (M5)")]),
        (id: "com.apple.CoreSimulator.SimRuntime.iOS-26-4", devices: [("A1B2C3D4-0004-4000-8000-000000000004", "iPhone 16e")]),
    ]

    static func captureSimulator(store: Store) async {
        guard let session = simulatorFixtures?.first else { return }

        let defaults = UserDefaults.standard
        let state = defaults.string(forKey: "snapshotSimulatorState") ?? "booted"
        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments[SimulatorSettings.enabledKey] = true
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)

        let selectedState = ["shutdown": "Shutdown", "booting": "Booting"][state] ?? "Booted"
        let listing = Data(simulatorDevicesJSON(selectedState: selectedState).utf8)
        SimctlRunner.stub = { arguments in arguments.starts(with: ["simctl", "list", "devices"]) ? String(decoding: listing, as: UTF8.self) : nil }
        let model = store.simulator
        model.installStub()
        await model.refresh()

        let parent = UUID()
        store.openShell(cwd: session.cwd, id: parent)
        store.tabs = store.tabs.map { $0.id == parent ? Tab(id: parent, kind: .claude, cwd: session.cwd, sessionID: session.id, terminal: $0.terminal) : $0 }
        store.activate(.tab(parent))
        if state != "none" { model.pick(udid: simulatorSelectedUDID, for: session.id) }
        if state == "booted", let frame = simulatorFrame() { model.frames.push(frame) }
        store.showSimulatorPane()
        try? await Task.sleep(for: .seconds(1.5))
        print("simulator snapshot \(state): \(model.devices.count) devices, pane \(store.shownPane?.rawValue ?? "hidden"), AXe \(model.hasAXe)")
    }

    private static func simulatorDevicesJSON(selectedState: String) -> String {
        let devices = Dictionary(uniqueKeysWithValues: simulatorRuntimes.map { runtime in
            (runtime.id, runtime.devices.map { ["udid": $0.0, "name": $0.1, "state": $0.0 == simulatorSelectedUDID ? selectedState : "Shutdown", "isAvailable": true] as [String: Any] })
        })
        let data = try? JSONSerialization.data(withJSONObject: ["devices": devices])
        return String(decoding: data ?? Data(), as: UTF8.self)
    }

    private static func simulatorFrame() -> CGImage? {
        let size = NSSize(width: 402, height: 874)
        let fixture = UserDefaults.standard.string(forKey: "snapshotSimulatorFrame").flatMap { NSImage(contentsOfFile: $0) }
        let image = fixture ?? NSImage(size: size, flipped: false) { rect in
            NSGradient(colors: [.systemIndigo, .systemPink, .systemOrange])?.draw(in: rect, angle: 65)
            return true
        }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}
#endif
