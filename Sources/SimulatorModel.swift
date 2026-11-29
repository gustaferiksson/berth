import AppKit
import BerthCore
import Foundation
import ImageIO
import os

nonisolated enum SimctlRunner {
    #if DEBUG
    nonisolated(unsafe) static var stub: (@Sendable ([String]) -> String?)?
    #endif

    static func run(executable: String = "/usr/bin/xcrun", arguments: [String], stdin: Data? = nil, timeout: Duration = .seconds(30)) async -> (status: Int32, output: String) {
        #if DEBUG
        if let stub {
            guard let output = stub(arguments) else { return (1, "The stubbed simctl refuses \(arguments.joined(separator: " "))") }

            return (0, output)
        }
        #endif
        return await Task.detached { SimctlProcess(executable: executable, arguments: arguments, stdin: stdin, timeout: timeout).run() }.value
    }
}

private final nonisolated class SimctlProcess: @unchecked Sendable {
    let executable: String
    let arguments: [String]
    let stdin: Data?
    let timeout: Duration

    init(executable: String, arguments: [String], stdin: Data?, timeout: Duration) {
        self.executable = executable
        self.arguments = arguments
        self.stdin = stdin
        self.timeout = timeout
    }

    func run() -> (status: Int32, output: String) {
        #if DEBUG
        dispatchPrecondition(condition: .notOnQueue(.main))
        #endif
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments
        let input = stdin.map { _ in Pipe() }
        if let input {
            process.standardInput = input
        } else {
            process.standardInput = FileHandle.nullDevice
        }
        let pipes = [Pipe(), Pipe()]
        process.standardOutput = pipes[0]
        process.standardError = pipes[1]
        do {
            try process.run()
        } catch {
            return (-1, error.localizedDescription)
        }

        if let input, let stdin {
            try? input.fileHandleForReading.close()
            _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            DispatchQueue.global().async {
                try? input.fileHandleForWriting.write(contentsOf: stdin)
                try? input.fileHandleForWriting.close()
            }
        }

        let collected = OSAllocatedUnfairLock(initialState: [Data(), Data()])
        let readers = DispatchGroup()
        for (index, handle) in pipes.map(\.fileHandleForReading).enumerated() {
            DispatchQueue.global().async(group: readers) {
                let data = handle.readDataToEndOfFile()
                collected.withLock { $0[index] = data }
            }
        }
        let timedOut = OSAllocatedUnfairLock(initialState: false)
        let pid = process.processIdentifier
        let timer = DispatchWorkItem {
            timedOut.withLock { $0 = true }
            kill(pid, SIGKILL)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(Int(timeout.components.seconds)), execute: timer)
        process.waitUntilExit()
        timer.cancel()
        // A daemon the tool started can keep the pipes open after the tool exits.
        _ = readers.wait(timeout: .now() + 2)
        if timedOut.withLock({ $0 }) { return (-2, "Timed out after \(timeout.components.seconds) seconds") }

        let text = collected.withLock { $0 }.map { String(decoding: $0, as: UTF8.self) }
        guard process.terminationStatus != 0 else { return (0, text[0]) }

        return (process.terminationStatus, (text[0] + text[1]).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

final class SimulatorFrameSink {
    private(set) var latest: CGImage?
    var onFrame: ((CGImage?) -> Void)?

    func push(_ image: CGImage) {
        latest = image
        onFrame?(image)
    }

    func clear() {
        latest = nil
        onFrame?(nil)
    }
}

@Observable
final class SimulatorModel {
    private(set) var hasSimctl = false
    private(set) var devices: [SimulatorDevice] = []
    private(set) var ownership = SimulatorOwnership()
    private(set) var transitions: [String: String] = [:]
    private(set) var axePath: String?
    private(set) var screenSizes: [String: CGSize] = [:]
    private(set) var streamNote: String?
    private(set) var chromes: [String: [DeviceChromeArt]] = [:]
    private(set) var islands: [String: CGRect] = [:]
    var errorMessage: String?
    @ObservationIgnored let access = BrowserAccess(subject: .simulator)
    @ObservationIgnored let frames = SimulatorFrameSink()
    @ObservationIgnored let axe = AxeRunner()
    @ObservationIgnored private var stream: SimulatorStream?
    @ObservationIgnored private var liveView: (udid: String, id: UUID)?
    @ObservationIgnored private(set) var isSendingInput = false
    @ObservationIgnored private var inputUDID: String?
    @ObservationIgnored private var pendingInputs: [SimulatorInput] = []
    @ObservationIgnored private var loadingScreenSizes: Set<String> = []
    @ObservationIgnored private var developerDirectory = ""
    @ObservationIgnored private var deviceTypeBundles: [String: String]?
    @ObservationIgnored private var loadingChromes: Set<String> = []
    @ObservationIgnored private var loadingIslands: Set<String> = []
    @ObservationIgnored var axeSearchPath = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin"]

    var hasAXe: Bool { axePath != nil }

    func detect() async {
        guard !hasSimctl else { return }

        let selected = await SimctlRunner.run(executable: "/usr/bin/xcode-select", arguments: ["-p"], timeout: .seconds(5))
        developerDirectory = selected.output.trimmingCharacters(in: .whitespacesAndNewlines)
        hasSimctl = selected.status == 0 && FileManager.default.isExecutableFile(atPath: developerDirectory + "/usr/bin/simctl")
    }

    #if DEBUG
    func installStub() {
        hasSimctl = true
        axeSearchPath = []
    }
    #endif

    func runAxe(udid: String, arguments: [String], stdin: Data? = nil) async -> Result<String, SimulatorError> {
        guard let axePath else { return .failure(SimulatorError("Input needs AXe. Install it with: brew install axe")) }

        let result = await axe.run(executable: axePath, udid: udid, arguments: arguments, stdin: stdin)
        guard result.status == 0 else { return .failure(SimulatorError(result.output.isEmpty ? "AXe failed" : result.output)) }

        return .success(result.output)
    }

    func loadScreenSize(of udid: String) async -> CGSize? {
        if let known = screenSizes[udid] { return known }
        guard loadingScreenSizes.insert(udid).inserted else { return nil }

        defer { loadingScreenSizes.remove(udid) }

        guard case let .success(outline) = await runAxe(udid: udid, arguments: ["describe-ui", "--udid", udid]), let size = AXeOutline.screenSize(Data(outline.utf8)) else { return nil }

        screenSizes[udid] = size
        return size
    }

    func loadChrome(for device: SimulatorDevice) async {
        guard let typeID = device.deviceTypeID, chromes[typeID] == nil, loadingChromes.insert(typeID).inserted else { return }

        defer { loadingChromes.remove(typeID) }

        if deviceTypeBundles == nil {
            let types = await SimctlRunner.run(arguments: ["simctl", "list", "devicetypes", "--json"])
            deviceTypeBundles = types.status == 0 ? SimulatorCatalog.deviceTypeBundles(from: Data(types.output.utf8)) : nil
        }

        let bundle = deviceTypeBundles?[typeID]
        let developer = developerDirectory
        chromes[typeID] = await Task.detached { bundle.map { DeviceChromeLoader.load(profileBundle: $0, developerDirectory: developer) } ?? [] }.value
    }

    func chrome(for device: SimulatorDevice?, aspect: CGFloat?) -> DeviceChromeArt? {
        guard let typeID = device?.deviceTypeID, let aspect else { return nil }

        return chromes[typeID]?.first { $0.display.matches(aspect: aspect) }
    }

    func state(of device: SimulatorDevice) -> String {
        transitions[device.udid] ?? device.state
    }

    func selectedDevice(for session: String) -> SimulatorDevice? {
        ownership.sessionDevice(for: session).flatMap { udid in devices.first { $0.udid == udid } }
    }

    func refresh() async {
        axePath = AxeRunner.locate(in: axeSearchPath)
        let result = await SimctlRunner.run(arguments: ["simctl", "list", "devices", "--json"])
        guard result.status == 0 else {
            errorMessage = "Could not list simulators. \(result.output)"
            return
        }

        devices = SimulatorCatalog.devices(from: Data(result.output.utf8))
    }

    @discardableResult
    func createDevice(for session: String) async -> String? {
        errorMessage = nil
        let runtimes = await SimctlRunner.run(arguments: ["simctl", "list", "runtimes", "--json"])
        guard runtimes.status == 0, let pair = SimulatorCatalog.creationPair(runtimes: Data(runtimes.output.utf8)) else {
            errorMessage = "No iOS runtime with an iPhone is installed"
            return nil
        }

        let created = await SimctlRunner.run(arguments: ["simctl", "create", SimulatorOwnership.newDeviceName(session: session), pair.deviceTypeID, pair.runtimeID])
        let udid = created.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard created.status == 0, !udid.isEmpty else {
            errorMessage = "Could not create a simulator. \(created.output)"
            return nil
        }

        ownership.claim(udid: udid, session: session, created: true)
        frames.clear()
        await refresh()
        return udid
    }

    func boot(udid: String, for session: String) async {
        errorMessage = nil
        pick(udid: udid, for: session)
        let wasShutdown = devices.first { $0.udid == udid }?.state == "Shutdown"
        transitions[udid] = "Booting"
        defer { transitions[udid] = nil }

        let booted = await SimctlRunner.run(arguments: ["simctl", "boot", udid])
        if booted.status != 0, !booted.output.contains("current state: Booted") {
            errorMessage = "Could not boot the simulator. \(booted.output)"
            await refresh()
            return
        }

        let ready = await SimctlRunner.run(arguments: ["simctl", "bootstatus", udid, "-b"], timeout: .seconds(180))
        if ready.status != 0 { errorMessage = "The simulator did not finish booting. \(ready.output)" }
        if wasShutdown { ownership.markBooted(udid) }
        await refresh()
    }

    func shutdown(udid: String) async {
        errorMessage = nil
        transitions[udid] = "Shutting Down"
        defer { transitions[udid] = nil }

        let result = await SimctlRunner.run(arguments: ["simctl", "shutdown", udid])
        if result.status != 0, !result.output.contains("current state: Shutdown") { errorMessage = "Could not shut the simulator down. \(result.output)" }
        ownership.markShutdown(udid)
        screenSizes[udid] = nil
        await refresh()
    }

    func delete(udid: String, for session: String) async {
        guard ownership.canDelete(session: session, udid: udid) else {
            errorMessage = "Berth only deletes simulators it created for this session"
            return
        }

        transitions[udid] = "Deleting"
        defer { transitions[udid] = nil }

        let result = await SimctlRunner.run(arguments: ["simctl", "delete", udid])
        if result.status != 0 { errorMessage = "Could not delete the simulator. \(result.output)" }
        ownership.markShutdown(udid)
        await refresh()
    }

    func pick(udid: String, for session: String) {
        guard ownership.sessionDevice(for: session) != udid else { return }

        ownership.claim(udid: udid, session: session, created: false)
        frames.clear()
    }

    func refreshFrame(of udid: String) async {
        guard liveView?.udid == udid, stream == nil else { return }

        await captureScreenshot(of: udid)
    }

    func showLive(of udid: String) async {
        guard !Task.isCancelled else { return }

        stream?.stop()
        stream = nil
        if let previous = liveView, previous.udid != udid || axePath == nil {
            axe.coolDown(udid: previous.udid)
        }
        streamNote = nil
        let id = UUID()
        liveView = (udid, id)
        defer {
            if liveView?.id == id {
                axe.coolDown(udid: udid)
                liveView = nil
            }
        }

        if let axePath {
            axe.warmUp(executable: axePath, udid: udid)
            Task { _ = await loadScreenSize(of: udid) }
            for attempt in 1...2 {
                let live = SimulatorStream()
                stream = live
                let reason = await live.run(executable: axePath, udid: udid, sink: frames)
                guard liveView?.id == id else { return }

                stream = nil
                guard let reason else { return }
                guard attempt == 1 else {
                    streamNote = reason + ", so the screen refreshes every two seconds"
                    break
                }

                streamNote = reason + ", trying again in 10 seconds"
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, liveView?.id == id else { return }
            }
        }
        while !Task.isCancelled, liveView?.id == id {
            await captureScreenshot(of: udid)
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func send(pointerFrom start: CGPoint, to end: CGPoint, in viewSize: CGSize, device udid: String) async {
        guard let axePath, inputUDID == nil || inputUDID == udid, pendingInputs.count < 20 else { return }
        guard let screen = screenSizes[udid] else {
            Task { _ = await loadScreenSize(of: udid) }
            return
        }
        guard let from = SimulatorScreen.deviceTap(viewPoint: start, viewSize: viewSize, screenPoints: screen),
              let to = SimulatorScreen.deviceTap(viewPoint: end, viewSize: viewSize, screenPoints: screen)
        else { return }

        let input: SimulatorInput = hypot(end.x - start.x, end.y - start.y) < 6 ? .tap(x: from.x, y: from.y) : .swipe(startX: from.x, startY: from.y, endX: to.x, endY: to.y)
        pendingInputs.append(input)
        guard !isSendingInput else { return }

        isSendingInput = true
        inputUDID = udid
        defer {
            inputUDID = nil
            isSendingInput = false
        }
        while !pendingInputs.isEmpty {
            let steps = pendingInputs.compactMap(AXeCommand.batchStep(for:))
            pendingInputs.removeAll(keepingCapacity: true)
            let result = await axe.batch(executable: axePath, udid: udid, steps: steps)
            guard result.status == 0 else {
                errorMessage = result.output.isEmpty ? "AXe failed" : result.output
                pendingInputs.removeAll(keepingCapacity: true)
                return
            }

            if pendingInputs.isEmpty { await refreshFrame(of: udid) }
        }
    }

    func stopStream() {
        stream?.stop()
        stream = nil
        if let liveView { axe.coolDown(udid: liveView.udid) }
        liveView = nil
    }

    func shutDownBootedByBerth() {
        stopStream()
        let finished = DispatchGroup()
        let processes = ownership.devicesToShutDownOnQuit(devices: devices).compactMap { udid -> Process? in
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/xcrun")
            process.arguments = ["simctl", "shutdown", udid]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            finished.enter()
            process.terminationHandler = { _ in finished.leave() }
            guard (try? process.run()) != nil else {
                finished.leave()
                return nil
            }

            return process
        }
        guard finished.wait(timeout: .now() + 4) == .timedOut else { return }

        for process in processes where process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }

    func captureScreenshot(of udid: String) async {
        let path = FileManager.default.temporaryDirectory.appending(path: "berth-simulator-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: path) }

        let result = await SimctlRunner.run(arguments: ["simctl", "io", udid, "screenshot", "--type=png", path.path])
        guard result.status == 0 else { return }

        let image = await Task.detached { CGImageSourceCreateWithURL(path as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }.value
        if let image { frames.push(image) }
    }

    func loadIsland(of udid: String) async {
        guard islands[udid] == nil, loadingIslands.insert(udid).inserted else { return }

        defer { loadingIslands.remove(udid) }

        let prefix = "berth-simulator-\(UUID().uuidString)"
        let directory = FileManager.default.temporaryDirectory
        let black = directory.appending(path: prefix + "-black.png")
        let ignored = directory.appending(path: prefix + "-ignored.png")
        defer {
            try? FileManager.default.removeItem(at: black)
            try? FileManager.default.removeItem(at: ignored)
        }

        let masked = await SimctlRunner.run(arguments: ["simctl", "io", udid, "screenshot", "--mask=black", black.path])
        guard masked.status == 0 else { return }

        let unmasked = await SimctlRunner.run(arguments: ["simctl", "io", udid, "screenshot", "--mask=ignored", ignored.path])
        guard unmasked.status == 0 else { return }

        let island = await Task.detached { () -> CGRect? in
            let images = [black, ignored].compactMap { path in
                CGImageSourceCreateWithURL(path as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
            }
            guard images.count == 2, let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

            let width = images[0].width
            let height = images[0].height
            guard images[1].width == width, images[1].height == height else { return nil }

            let bytesPerRow = width * 4
            let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            let buffers = images.compactMap { image -> [UInt8]? in
                var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
                let decoded = pixels.withUnsafeMutableBytes { buffer in
                    guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: bitmapInfo) else { return false }

                    context.draw(image, in: rect)
                    return true
                }
                return decoded ? pixels : nil
            }
            guard buffers.count == 2 else { return nil }

            return DeviceIsland.bounds(masked: buffers[0], unmasked: buffers[1], width: width, height: height)
        }.value
        if let island { islands[udid] = island }
    }
}

extension Store {
    var isSimulatorAvailable: Bool {
        UserDefaults.standard.bool(forKey: SimulatorSettings.enabledKey) && simulator.hasSimctl
    }

    func showSimulatorPane() {
        guard let session = sessionTab, isSimulatorAvailable else { return }

        launcherMode = nil
        isHarborShown = false
        leaveTerminalPane(of: session)
        sessionPanes[session.id] = .simulator
    }

    func resetSimulatorPanes() {
        sessionPanes = sessionPanes.filter { $0.value != .simulator }
    }
}
