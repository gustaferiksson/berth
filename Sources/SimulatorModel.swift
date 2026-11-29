import AppKit
import BerthCore
import Foundation
import ImageIO
import IOSurface
import os
import QuartzCore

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

final class SimulatorFrameSink: NSObject {
    private(set) var latest: CGImage?
    private var surface: IOSurface?
    private(set) weak var view: NSView?
    private var displayLink: CADisplayLink?
    var onFrame: (() -> Void)?

    #if DEBUG
    private(set) var surfaceAssignments = 0
    #endif

    var aspect: CGFloat? {
        if let surface { return CGFloat(IOSurfaceGetWidth(surface)) / CGFloat(IOSurfaceGetHeight(surface)) }

        return latest.map { CGFloat($0.width) / CGFloat($0.height) }
    }

    func attach(to view: NSView, screen: NSScreen? = nil, onFrame: (() -> Void)? = nil) {
        displayLink?.invalidate()
        self.view = view
        self.onFrame = onFrame
        let selector = #selector(presentSurface(_:))
        let link = screen?.displayLink(target: self, selector: selector) ?? view.displayLink(target: self, selector: selector)
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        displayLink = link
        view.layer?.contents = latest
        damage()
    }

    func detach(from view: NSView) {
        guard self.view === view else { return }

        displayLink?.invalidate()
        displayLink = nil
        self.view = nil
        onFrame = nil
    }

    func push(_ image: CGImage) {
        surface = nil
        displayLink?.isPaused = true
        latest = image
        view?.layer?.contents = image
        onFrame?()
    }

    func push(_ surface: IOSurface) {
        latest = nil
        self.surface = surface
        damage()
        onFrame?()
    }

    func damage() {
        guard surface != nil else { return }

        displayLink?.isPaused = false
    }

    @objc private func presentSurface(_ link: CADisplayLink) {
        link.isPaused = true
        guard let surface, let layer = view?.layer else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = surface
        CATransaction.commit()
        #if DEBUG
        surfaceAssignments += 1
        #endif
    }

    func clear() {
        latest = nil
        surface = nil
        displayLink?.isPaused = true
        view?.layer?.contents = nil
        onFrame?()
    }
}

@Observable
final class SimulatorModel {
    enum TouchPhase {
        case began, moved, ended
    }

    private(set) var hasSimctl = false
    private(set) var devices: [SimulatorDevice] = []
    private(set) var ownership = SimulatorOwnership()
    private(set) var transitions: [String: String] = [:]
    private(set) var axePath: String?
    private(set) var screenSizes: [String: CGSize] = [:]
    private(set) var streamNote: String?
    private var activeHelper: SimulatorHelperClient?
    private(set) var helperFailed = false
    private(set) var chromes: [String: [DeviceChromeArt]] = [:]
    var errorMessage: String?
    @ObservationIgnored let access = BrowserAccess(subject: .simulator)
    @ObservationIgnored let frames = SimulatorFrameSink()
    @ObservationIgnored let axe = AxeRunner()
    @ObservationIgnored private var stream: SimulatorStream?
    @ObservationIgnored private var helper: SimulatorHelperClient?
    @ObservationIgnored private var liveID: UUID?
    @ObservationIgnored private var liveUDID: String?
    @ObservationIgnored private var isInputBusy = false
    @ObservationIgnored private var loadingScreenSizes: Set<String> = []
    @ObservationIgnored private var developerDirectory = ""
    @ObservationIgnored private var deviceTypeBundles: [String: String]?
    @ObservationIgnored private var loadingChromes: Set<String> = []
    @ObservationIgnored var axeSearchPath = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin"]

    var hasAXe: Bool { axePath != nil }
    var helperExecutable: URL? {
        guard Snapshot.output == nil, SettingsSnapshot.output == nil, !Snapshot.probesSimulatorLatency else { return nil }

        return SimulatorHelperClient.executable
    }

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

        let result = await runAxe(udid: udid, arguments: ["describe-ui", "--udid", udid])
        if let known = screenSizes[udid] { return known }
        guard case let .success(outline) = result, let size = AXeOutline.screenSize(Data(outline.utf8)) else { return nil }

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
        guard liveUDID == udid, let liveID, helper == nil, stream == nil else { return }

        await captureScreenshot(of: udid, liveID: liveID)
    }

    func showLive(of udid: String) async {
        guard !Task.isCancelled else { return }

        stopStream()
        let liveID = UUID()
        self.liveID = liveID
        liveUDID = udid
        streamNote = nil
        helperFailed = false
        defer {
            if self.liveID == liveID { stopStream() }
        }

        if let executable = helperExecutable {
            for attempt in 1...2 {
                let client = SimulatorHelperClient()
                helper = client
                let reason = await client.run(executable: executable, udid: udid) { event in
                    guard self.liveID == liveID else { return }

                    switch event {
                    case let .ready(points, _, surface, _):
                        screenSizes[udid] = points
                        activeHelper = client
                        frames.push(surface)

                    case let .surface(surface):
                        frames.push(surface)

                    case .frame:
                        frames.damage()

                    case .ended:
                        break
                    }
                }
                guard self.liveID == liveID, !Task.isCancelled, let reason else { return }

                activeHelper = nil
                helper = nil
                if attempt == 2 {
                    helperFailed = true
                    let reason = reason.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    streamNote = hasAXe ? "\(reason), so input and the live view use AXe." : "\(reason)."
                    break
                }

                try? await Task.sleep(for: .seconds(1))
                guard self.liveID == liveID, !Task.isCancelled else { return }
            }
        }

        if let axePath {
            Task { _ = await loadScreenSize(of: udid) }
            for attempt in 1...2 {
                let live = SimulatorStream()
                stream = live
                let reason = await live.run(executable: axePath, udid: udid, sink: frames)
                guard self.liveID == liveID, !Task.isCancelled, let reason else { return }

                stream = nil
                guard attempt == 1 else {
                    streamNote = reason + ", so the screen refreshes every two seconds"
                    break
                }

                streamNote = reason + ", trying again in 10 seconds"
                try? await Task.sleep(for: .seconds(10))
                guard self.liveID == liveID, !Task.isCancelled else { return }
            }
        }
        while self.liveID == liveID, !Task.isCancelled {
            await captureScreenshot(of: udid, liveID: liveID)
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func activeHelper(for udid: String) -> SimulatorHelperClient? {
        guard let activeHelper, liveUDID == udid, activeHelper.isRunning else { return nil }

        return activeHelper
    }

    func touch(_ phase: TouchPhase, at point: CGPoint, in viewSize: CGSize, device udid: String) -> CGPoint? {
        guard let helper = activeHelper(for: udid), let screen = screenSizes[udid],
              viewSize.width > 0, viewSize.height > 0 else { return nil }

        var location = point
        if phase != .began {
            let scale = min(viewSize.width / screen.width, viewSize.height / screen.height)
            let insetX = (viewSize.width - screen.width * scale) / 2
            let insetY = (viewSize.height - screen.height * scale) / 2
            location.x = min(max(point.x, insetX), insetX + screen.width * scale)
            location.y = min(max(point.y, insetY), insetY + screen.height * scale)
        }
        guard let mapped = SimulatorScreen.deviceTap(viewPoint: location, viewSize: viewSize, screenPoints: screen) else { return nil }

        let command: SimulatorHelperProtocol.Command = switch phase {
        case .began: .down(x: mapped.x, y: mapped.y)
        case .moved: .move(x: mapped.x, y: mapped.y)
        case .ended: .up(x: mapped.x, y: mapped.y)
        }
        helper.send(command)
        return location
    }

    func press(button: SimulatorHelperProtocol.Button, direction: SimulatorHelperProtocol.Direction? = nil) {
        guard let activeHelper else { return }

        if let direction {
            activeHelper.send(.button(button, direction))
        } else {
            activeHelper.send(.button(button, .down))
            activeHelper.send(.button(button, .up))
        }
    }

    func key(usage: UInt16, direction: SimulatorHelperProtocol.Direction) {
        activeHelper?.send(.key(usage, direction))
    }

    func send(pointerFrom start: CGPoint, to end: CGPoint, in viewSize: CGSize, device udid: String) async {
        guard hasAXe, !isInputBusy else { return }
        guard let screen = screenSizes[udid] else {
            Task { _ = await loadScreenSize(of: udid) }
            return
        }
        guard let from = SimulatorScreen.deviceTap(viewPoint: start, viewSize: viewSize, screenPoints: screen),
              let to = SimulatorScreen.deviceTap(viewPoint: end, viewSize: viewSize, screenPoints: screen)
        else { return }

        isInputBusy = true
        defer { isInputBusy = false }

        let input: SimulatorInput = hypot(end.x - start.x, end.y - start.y) < 6 ? .tap(x: from.x, y: from.y) : .swipe(startX: from.x, startY: from.y, endX: to.x, endY: to.y)
        let command = AXeCommand.arguments(for: input, udid: udid)
        if case let .failure(error) = await runAxe(udid: udid, arguments: command.arguments, stdin: command.stdin) {
            errorMessage = error.message
            return
        }

        await refreshFrame(of: udid)
    }

    func stopStream() {
        liveID = nil
        liveUDID = nil
        activeHelper = nil
        helper?.stop()
        helper = nil
        stream?.stop()
        stream = nil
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

    private func captureScreenshot(of udid: String, liveID: UUID) async {
        let path = FileManager.default.temporaryDirectory.appending(path: "berth-simulator-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: path) }

        let result = await SimctlRunner.run(arguments: ["simctl", "io", udid, "screenshot", "--type=png", "--mask=black", path.path])
        guard result.status == 0 else { return }

        let image = await Task.detached { CGImageSourceCreateWithURL(path as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }.value
        if self.liveID == liveID, !Task.isCancelled, let image { frames.push(image) }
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
