#if DEBUG
import AppKit
import BerthCore
import CoreImage
import Darwin
import Foundation
import SwiftUI

extension Snapshot {
    static let simulatorPressName = UserDefaults.standard.string(forKey: "snapshotSimulatorPress")
    static var simulatorPressHandlers: [String: @MainActor () async -> Void] = [:]
    static let simulatorHardwareUDID: String? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-snapshotSimulatorHardware") else { return nil }

        return arguments.dropFirst(index + 1).first ?? ""
    }()

    static let simulatorFixtures: [SessionSummary]? = {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "snapshotSimulator") || defaults.bool(forKey: "snapshotSimulatorCap") else { return nil }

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
        (kind: "home", udid: "A1B2C3D4-0006-4000-8000-000000000006", name: "iPhone 8", type: "iPhone-8", frame: CGSize(width: 375, height: 667)),
    ]
    private static var simulatorSelected: (kind: String, udid: String, name: String, type: String, frame: CGSize) {
        let defaults = UserDefaults.standard
        let kind = defaults.bool(forKey: "snapshotSimulatorCap") ? "iphone" : defaults.string(forKey: "snapshotSimulatorDevice") ?? "iphone"
        return simulatorFixtureDevices.first { $0.kind == kind } ?? simulatorFixtureDevices[0]
    }

    static func captureSimulator(store: Store, window: NSWindow) async {
        guard let session = simulatorFixtures?.first else { return }

        let defaults = UserDefaults.standard
        let cap = defaults.bool(forKey: "snapshotSimulatorCap")
        let state = cap ? "shutdown" : defaults.string(forKey: "snapshotSimulatorState") ?? "booted"
        store.simulatorScale = defaults.string(forKey: "snapshotSimulatorScale").flatMap(SimulatorScale.init(rawValue:)) ?? .fit
        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments[SimulatorSettings.enabledKey] = true
        if cap { arguments[SimulatorSettings.maxRunningKey] = 1 }
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)

        let selectedState = ["shutdown": "Shutdown", "booting": "Booting"][state] ?? "Booted"
        let model = store.simulator
        await model.detect()
        let outsideUDID = cap ? simulatorFixtureDevices.first { $0.kind == "air" }?.udid : nil
        let listing = Data(simulatorDevicesJSON(selectedState: selectedState, outsideUDID: outsideUDID).utf8)
        SimctlRunner.stub = { arguments in
            if arguments.starts(with: ["simctl", "list", "devicetypes"]) { return realSimctl(arguments) }

            return arguments.starts(with: ["simctl", "list", "devices"]) ? String(decoding: listing, as: UTF8.self) : nil
        }
        let selected = simulatorSelected
        let points = selected.kind == "duo" ? CGSize(width: 466, height: 678) : selected.frame
        model.installStub(screenSizes: [selected.udid: points])
        if simulatorPressName != nil || defaults.string(forKey: "snapshotSimulatorClick") != nil {
            model.commandRecorder = { arguments in print("simulator snapshot axe \(arguments)") }
        }
        await model.refresh()
        if simulatorPressName != nil, let device = model.devices.first(where: { $0.udid == selected.udid }) {
            await model.loadChrome(for: device)
        }

        let parent = UUID()
        store.openShell(cwd: session.cwd, id: parent)
        store.tabs.replaceAll(store.tabs.map { $0.id == parent ? Tab(id: parent, kind: .claude, cwd: session.cwd, sessionID: session.id, terminal: $0.terminal) : $0 })
        store.activate(.tab(parent))
        if state != "none" { model.pick(udid: simulatorSelected.udid, for: session.id) }
        if state == "booted", let frame = simulatorFrame() { model.frames.push(frame) }
        store.showSimulatorPane()
        if cap { await model.boot(udid: simulatorSelected.udid, for: session.id) }
        try? await Task.sleep(for: .seconds(1.5))
        print("simulator snapshot \(state): \(model.devices.count) devices, pane \(store.shownPane?.rawValue ?? "hidden"), AXe \(model.hasAXe)")
        if let click = defaults.string(forKey: "snapshotSimulatorClick") {
            probeSimulatorClick(click, window: window, state: state)
        }
        if let name = simulatorPressName {
            window.contentView?.layoutSubtreeIfNeeded()
            if let press = simulatorPressHandlers[name] {
                await press()
            } else {
                print("simulator snapshot press \(name) could not find a drawn button")
            }
        }
    }

    static func probeSimulatorHardware(_ udid: String, store: Store) async -> Never {
        let environment = ProcessInfo.processInfo.environment
        guard !store.persistsTabs, let home = environment["CFFIXED_USER_HOME"], home.hasPrefix("/"),
              let realHome = getpwuid(getuid()).map({ String(cString: $0.pointee.pw_dir) }),
              UUID(uuidString: udid) != nil
        else { fail("-snapshotSimulatorHardware needs a booted device UDID and a temporary CFFIXED_USER_HOME") }

        let fixedHome = URL(filePath: home).resolvingSymlinksInPath().standardizedFileURL.path
        let temporaryRoots = [URL(filePath: "/tmp"), FileManager.default.temporaryDirectory]
        guard fixedHome != URL(filePath: realHome).resolvingSymlinksInPath().standardizedFileURL.path,
              temporaryRoots.contains(where: { fixedHome.hasPrefix($0.resolvingSymlinksInPath().standardizedFileURL.path + "/") })
        else { fail("-snapshotSimulatorHardware needs CFFIXED_USER_HOME in a temporary directory") }

        let model = store.simulator
        await model.detect()
        guard model.hasSimctl else { fail("simctl is unavailable") }

        if let error = await model.refresh() { fail(error.message) }
        guard let device = model.devices.first(where: { $0.udid.caseInsensitiveCompare(udid) == .orderedSame && $0.isBooted }),
              model.helperExecutable != nil
        else { fail("-snapshotSimulatorHardware needs a booted device and the bundled helper") }

        let live = Task { await model.showLive(of: device.udid, scale: .fit) }
        let deadline = ContinuousClock.now + .seconds(20)
        while model.activeHelper(for: device.udid) == nil, model.activeDisplays[device.udid] == nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        if model.activeDisplays[device.udid] != nil {
            live.cancel()
            await probeSimulatorFold(model: model, device: device, folder: fixedHome)
        }
        guard model.activeHelper(for: device.udid) != nil else { fail("the helper did not become ready") }

        let hold = { (page: Int, usage: Int, seconds: Double) async in
            await model.input.button(usagePage: page, usage: usage, isDown: true, device: device.udid)
            try? await Task.sleep(for: .seconds(seconds))
            await model.input.button(usagePage: page, usage: usage, isDown: false, device: device.udid)
        }
        let steps: [(name: String, page: Int, usage: Int, seconds: Double)] = [
            ("home", 12, 64, 0.05), ("lock", 12, 48, 0.05), ("unlock", 12, 48, 0.05), ("powerhold", 12, 48, 3),
            ("volume-up", 12, 233, 0.05), ("volume-down", 12, 234, 0.05), ("mute", 11, 46, 0.05), ("action", 11, 45, 0.05),
        ]
        let only = UserDefaults.standard.string(forKey: "snapshotSimulatorHardwareOnly")?.split(separator: ",").map(String.init)
        for step in steps where only?.contains(step.name) ?? true {
            await hold(step.page, step.usage, step.seconds)
            FileHandle.standardOutput.write(Data("STEP \(step.name)\n".utf8))
            try? await Task.sleep(for: .seconds(5))
        }
        if only == nil { _ = await probeSimulatorMapping(model: model, device: device) }
        live.cancel()
        exit(0)
    }

    private static func probeSimulatorFold(model: SimulatorModel, device: SimulatorDevice, folder: String) async -> Never {
        let udid = device.udid
        let screen = SimulatorScreen(
            frames: model.frames, hasFrame: .constant(false), aspect: .constant(nil), isVisible: .constant(true), activeHelper: { nil },
            onPointer: { start, end, size in Task { await model.send(pointerFrom: start, to: end, in: size, device: udid) } },
            onTouch: { _, _, _ in nil }, onKey: { _, _ in }, onScreenChange: { _ in }
        )
        var failures = 0
        for hinge in SimulatorHinge.allCases {
            if case let .failure(error) = await model.setHinge(hinge, of: udid) { fail(error.message) }

            _ = await SimctlRunner.run(arguments: ["simctl", "terminate", udid, "com.apple.Preferences"])
            _ = await SimctlRunner.run(arguments: ["simctl", "launch", udid, "com.apple.Preferences"])
            guard let points = model.screenSizes[udid] else { fail("no screen size with the device \(hinge.rawValue)") }

            let host = NSHostingView(rootView: screen.frame(width: points.width, height: points.height))
            host.sizingOptions = []
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: points), styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let live = Task { await model.showLive(of: udid, scale: .fit) }
            try? await Task.sleep(for: .seconds(6))
            host.layoutSubtreeIfNeeded()
            guard let view = model.frames.view as? SimulatorScreen.ScreenView, let aspect = model.frames.aspect, let surface = model.frames.surface,
                  let context = CGContext(data: nil, width: Int(points.width), height: Int(points.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { fail("no live frame with the device \(hinge.rawValue)") }

            // render(in:) leaves out IOSurface contents.
            let frame = CIImage(ioSurface: surface)
            view.screenLayer.contents = CIContext().createCGImage(frame, from: frame.extent)
            view.layer?.render(in: context)
            let path = folder + "/\(hinge.rawValue).png"
            if let image = context.makeImage() { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(filePath: path)) }

            let before = await model.runAxe(udid: udid, arguments: ["describe-ui", "--udid", udid])
            guard case let .success(outline) = before, let row = AXeOutline.frame(ofLabel: "Accessibility", in: Data(outline.utf8)) else { fail("no Settings row with the device \(hinge.rawValue)") }

            let click = CGPoint(x: row.midX, y: row.midY)
            view.onPointer(click, click, view.bounds.size)
            try? await Task.sleep(for: .seconds(3))
            let isTapped = await model.runAxe(udid: udid, arguments: ["describe-ui", "--udid", udid]) != before
            let isFitted = abs(aspect / (points.width / points.height) - 1) < 0.01
            if !isFitted || !isTapped || model.streamNote != nil { failures += 1 }
            print("FOLD \(hinge.rawValue) fitted \(isFitted) tapped \(isTapped) note \(model.streamNote ?? "none") screen \(Int(points.width))x\(Int(points.height)) \(path)")
            live.cancel()
            await live.value
        }
        print(failures == 0 ? "FOLD PASS" : "FOLD FAIL")
        exit(failures == 0 ? 0 : 1)
    }

    static func probeSimulatorMapping(model: SimulatorModel, device: SimulatorDevice) async -> Bool {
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

    private static func probeSimulatorClick(_ click: String, window: NSWindow, state: String) {
        let fractions = click.split(separator: ",", omittingEmptySubsequences: false)
        guard fractions.count == 2, let x = Double(fractions[0]), let y = Double(fractions[1]), (0...1).contains(x), (0...1).contains(y) else {
            print("simulator snapshot click needs two fractions from 0 to 1")
            return
        }
        guard state == "booted", let content = window.contentView else {
            print("simulator snapshot click needs a booted device and a screen")
            return
        }

        content.layoutSubtreeIfNeeded()
        var views = [content]
        while let view = views.popLast() {
            if let screen = view as? SimulatorScreen.ScreenView, !screen.bounds.isEmpty {
                let size = screen.bounds.size
                let point = CGPoint(x: x * size.width, y: y * size.height)
                screen.onPointer(point, point, size)
                return
            }
            views.append(contentsOf: view.subviews)
        }
        print("simulator snapshot click could not find the screen")
    }

    private static func simulatorDevicesJSON(selectedState: String, outsideUDID: String?) -> String {
        let selectedUDID = simulatorSelected.udid
        let entries = simulatorFixtureDevices.map { device in
            let state = if device.udid == outsideUDID {
                "Booted"
            } else if device.udid == selectedUDID {
                selectedState
            } else {
                "Shutdown"
            }
            return ["udid": device.udid, "name": device.name, "state": state, "isAvailable": true, "deviceTypeIdentifier": simulatorTypePrefix + device.type] as [String: Any]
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
