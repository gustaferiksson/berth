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
        assertingOffMain { process.waitUntilExit() }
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
    private(set) var surface: IOSurface?
    private(set) var rotation = 0
    private(set) weak var view: NSView?
    private weak var layer: CALayer?
    private var displayLink: CADisplayLink?
    var onFrame: (() -> Void)?

    #if DEBUG
    private(set) var surfaceAssignments = 0
    #endif

    var aspect: CGFloat? {
        if let surface {
            let mounted = CGFloat(IOSurfaceGetWidth(surface)) / CGFloat(IOSurfaceGetHeight(surface))
            return rotation.isMultiple(of: 180) ? mounted : 1 / mounted
        }

        return latest.map { CGFloat($0.width) / CGFloat($0.height) }
    }

    func attach(to view: NSView, layer: CALayer? = nil, screen: NSScreen? = nil, onFrame: (() -> Void)? = nil) {
        displayLink?.invalidate()
        self.view = view
        self.layer = layer ?? view.layer
        self.onFrame = onFrame
        let selector = #selector(presentSurface(_:))
        let link = screen?.displayLink(target: self, selector: selector) ?? view.displayLink(target: self, selector: selector)
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        displayLink = link
        self.layer?.contents = latest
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
        rotate(to: 0)
        displayLink?.isPaused = true
        latest = image
        layer?.contents = image
        onFrame?()
    }

    func push(_ surface: IOSurface, rotation: Int = 0) {
        latest = nil
        self.surface = surface
        rotate(to: rotation)
        damage()
        onFrame?()
    }

    private func rotate(to degrees: Int) {
        guard rotation != degrees else { return }

        rotation = degrees
        view?.needsLayout = true
    }

    func damage() {
        guard surface != nil else { return }

        displayLink?.isPaused = false
    }

    @objc private func presentSurface(_ link: CADisplayLink) {
        link.isPaused = true
        guard let surface, let layer else { return }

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
        layer?.contents = nil
        onFrame?()
    }
}

@Observable
final class SimulatorModel {
    enum TouchPhase {
        case began, moved, ended
    }

    private(set) var hasSimctl = false
    private(set) var devices: [SimulatorDevice] = [] {
        didSet { runtimes = Dictionary(grouping: devices, by: \.runtimeName).sorted { $0.key > $1.key }.map { (name: $0.key, devices: $0.value) } }
    }

    private(set) var runtimes: [(name: String, devices: [SimulatorDevice])] = []
    private(set) var allDevices: [SimulatorDevice] = []
    private(set) var ownership = SimulatorOwnership()
    private(set) var transitions: [String: String] = [:]
    private(set) var axePath: String?
    private(set) var screenSizes: [String: CGSize] = [:]
    private(set) var activeDisplays: [String: SimulatorDisplay] = [:]
    private(set) var streamNote: String?
    private var activeHelper: SimulatorHelperClient?
    private(set) var helperFailed = false
    private(set) var chromes: [String: [DeviceChromeArt]] = [:]
    private(set) var capRefusal: SimulatorCap.Refusal?
    private(set) var screenshotMessage: String?
    var errorMessage: String?
    var input: any SimulatorInputBackend
    @ObservationIgnored let access = BrowserAccess(subject: .simulator)
    @ObservationIgnored let frames = SimulatorFrameSink()
    @ObservationIgnored let axe = AxeRunner()
    @ObservationIgnored private weak var connection: MachineConnection?
    // Outlives the connection, so a removed Mac's model never acts on this one's simulators.
    @ObservationIgnored private let isRemote: Bool
    @ObservationIgnored private var stream: SimulatorStream?
    @ObservationIgnored private var helper: SimulatorHelperClient?
    @ObservationIgnored private var liveID: UUID?
    @ObservationIgnored private var liveUDID: String?
    @ObservationIgnored private var isInputBusy = false
    @ObservationIgnored private var loadingScreenSizes: Set<String> = []
    @ObservationIgnored private var singleScreenDevices: Set<String> = []
    @ObservationIgnored private var developerDirectory = ""
    @ObservationIgnored private var deviceTypeBundles: [String: String]?
    @ObservationIgnored private var loadingChromes: Set<String> = []
    @ObservationIgnored private var bootTask: Task<Result<String, SimulatorError>, Never>?
    @ObservationIgnored private var screenshotMessageTask: Task<Void, Never>?
    @ObservationIgnored private var savingScreenshots: Set<String> = []
    @ObservationIgnored private var changingAppearances: Set<String> = []
    @ObservationIgnored var axeSearchPath = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin"]

    #if DEBUG
    @ObservationIgnored private var isStubbed = false
    @ObservationIgnored var commandRecorder: (([String]) -> Void)?
    #endif

    init(connection: MachineConnection? = nil) {
        self.connection = connection
        isRemote = connection != nil
        let axe = AxeInputBackend()
        let router = HelperInputBackend(fallback: axe)
        input = router
        axe.model = self
        router.model = self
    }

    var hasAXe: Bool { axePath != nil }
    var helperExecutable: URL? {
        guard Snapshot.output == nil || UserDefaults.standard.string(forKey: "snapshotMachine") != nil, !Snapshot.probesSimulatorLatency else { return nil }

        return SimulatorHelperClient.executable
    }

    var isReachable: Bool { !isRemote || connection?.sharesSimulators == true }

    var remoteState: RemoteSimulatorState {
        RemoteSimulatorState(hasSimctl: hasSimctl, axePath: axePath, devices: devices, ownership: ownership, transitions: transitions, displays: activeDisplays, capRefusal: capRefusal)
    }

    /// Returns the sessions whose device has just booted.
    func mirror(_ state: RemoteSimulatorState) -> [String] {
        let wasRunning = Set(devices.filter(\.isBooted).map(\.udid))
        let booted = devices.isEmpty ? [] : state.devices.filter { $0.isBooted && !wasRunning.contains($0.udid) }
        hasSimctl = state.hasSimctl
        axePath = state.axePath
        devices = state.devices
        ownership = state.ownership
        transitions = state.transitions
        activeDisplays = state.displays
        if let capRefusal, errorMessage == capRefusal.message { errorMessage = state.capRefusal?.message }
        capRefusal = state.capRefusal
        for (udid, display) in state.displays { screenSizes[udid] = display.points }
        return booted.compactMap { ownership.session(owning: $0.udid) }
    }

    /// Nil when the simulators are on this Mac.
    private func forward(_ action: RemoteSimulatorAction) async -> RemoteSimulatorResult? {
        guard isRemote else { return nil }
        guard let connection else { return RemoteSimulatorResult(error: "That Mac was removed.") }

        let result = await connection.simulator(action)
        switch action {
        case .create, .boot, .shutDown, .delete, .toggleAppearance: errorMessage = result.error
        case .refresh, .pick: if let error = result.error { errorMessage = error }
        case .hinge, .axe, .screenshot, .chrome, .dismissCapRefusal: break
        }
        return result
    }

    func detect() async {
        guard !isRemote, !hasSimctl else { return }

        let selected = await SimctlRunner.run(executable: "/usr/bin/xcode-select", arguments: ["-p"], timeout: .seconds(5))
        developerDirectory = selected.output.trimmingCharacters(in: .whitespacesAndNewlines)
        hasSimctl = selected.status == 0 && FileManager.default.isExecutableFile(atPath: developerDirectory + "/usr/bin/simctl")
    }

    #if DEBUG
    func installStub(screenSizes: [String: CGSize]) {
        hasSimctl = true
        axeSearchPath = []
        self.screenSizes = screenSizes
        isStubbed = true
    }
    #endif

    func runAxe(udid: String, arguments: [String], stdin: Data? = nil) async -> Result<String, SimulatorError> {
        #if DEBUG
        if let commandRecorder {
            commandRecorder(arguments)
            return .success("")
        }
        #endif
        if let result = await forward(.axe(udid: udid, arguments: arguments)) { return result.outcome }
        guard let axePath else { return .failure(SimulatorError("Input needs AXe. Install it with brew install axe")) }

        // AXe 1 reports success on an iPhone Duo without the touch arriving.
        if ["tap", "type", "swipe", "button", "hinge"].contains(arguments.first), await !drivesSeveralScreens(axe: axePath),
           await SimulatorDisplay.inUse(among: Self.displays(of: udid)) != nil {
            return .failure(SimulatorError("A simulator with two screens needs AXe 2 or later. Update it with: brew upgrade axe"))
        }

        let result = await axe.run(executable: axePath, udid: udid, arguments: arguments, stdin: stdin)
        guard result.status == 0 else { return .failure(SimulatorError(result.output.isEmpty ? "AXe failed" : result.output)) }

        return .success(result.output)
    }

    private func drivesSeveralScreens(axe path: String) async -> Bool {
        let version = await SimctlRunner.run(executable: path, arguments: ["--version"], timeout: .seconds(5))
        return AXeCommand.drivesSeveralScreens(version: version.output)
    }

    private static func displays(of udid: String) async -> [SimulatorDisplay] {
        let result = await SimctlRunner.run(arguments: ["devicectl", "--quiet", "device", "info", "displays", "--device", udid, "--json-output", "-"], timeout: .seconds(5))
        return result.status == 0 ? SimulatorDisplay.integrated(devicectl: Data(result.output.utf8)) : []
    }

    func loadActiveDisplay(of udid: String) async {
        guard !isRemote, !singleScreenDevices.contains(udid) else { return }

        let displays = await Self.displays(of: udid)
        if displays.count == 1 { singleScreenDevices.insert(udid) }
        guard let active = SimulatorDisplay.inUse(among: displays), activeDisplays[udid] != active else { return }

        activeDisplays[udid] = active
        screenSizes[udid] = active.points
    }

    func setHinge(_ hinge: SimulatorHinge, of udid: String) async -> Result<String, SimulatorError> {
        if let result = await forward(.hinge(udid: udid, hinge: hinge)) { return result.outcome }

        await loadActiveDisplay(of: udid)
        guard activeDisplays[udid] != nil else { return .failure(SimulatorError("This simulator has one screen and no hinge")) }

        let result = await runAxe(udid: udid, arguments: ["hinge", "set", hinge.rawValue, "--udid", udid])
        if case .success = result { await loadActiveDisplay(of: udid) }
        return result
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

        if let result = await forward(.chrome(deviceTypeID: typeID)) {
            guard result.error == nil else { return }

            chromes[typeID] = await Task.detached { DeviceChromeLoader.load(files: result.files) }.value
            return
        }

        chromes[typeID] = await loadedChrome(typeID) { DeviceChromeLoader.load(profileBundle: $0, developerDirectory: $1) } ?? []
    }

    func chromeFiles(for typeID: String) async -> [String: Data] {
        await loadedChrome(typeID) { DeviceChromeLoader.files(profileBundle: $0, developerDirectory: $1) } ?? [:]
    }

    private func loadedChrome<Loaded: Sendable>(_ typeID: String, load: @escaping @Sendable (_ bundle: String, _ developerDirectory: String) -> Loaded) async -> Loaded? {
        if deviceTypeBundles == nil {
            let types = await SimctlRunner.run(arguments: ["simctl", "list", "devicetypes", "--json"])
            deviceTypeBundles = types.status == 0 ? SimulatorCatalog.deviceTypeBundles(from: Data(types.output.utf8)) : nil
        }

        guard let bundle = deviceTypeBundles?[typeID] else { return nil }

        let developer = developerDirectory
        return await Task.detached { load(bundle, developer) }.value
    }

    func chrome(for device: SimulatorDevice?, aspect: CGFloat?) -> DeviceChromeArt? {
        guard let typeID = device?.deviceTypeID, let aspect else { return nil }

        return chromes[typeID]?.first { $0.display.matches(aspect: aspect) }
    }

    func state(of device: SimulatorDevice) -> String {
        transitions[device.udid] ?? device.state
    }

    func rekey(from old: String, to new: String) {
        ownership.rekey(from: old, to: new)
        access.rekey(from: old, to: new)
    }

    func selectedDevice(for session: String) -> SimulatorDevice? {
        ownership.sessionDevice(for: session).flatMap { udid in devices.first { $0.udid == udid } }
    }

    @discardableResult
    func refresh() async -> SimulatorError? {
        if let result = await forward(.refresh) { return result.error.map(SimulatorError.init) }

        axePath = AxeRunner.locate(in: axeSearchPath)
        let result = await SimctlRunner.run(arguments: ["simctl", "list", "devices", "--json"])
        guard result.status == 0, let listed = try? SimulatorCatalog.allDevices(from: Data(result.output.utf8)) else {
            let message = result.status == 0 ? "Could not read the simulator list" : "Could not list simulators. \(result.output)"
            errorMessage = message
            return SimulatorError(message)
        }

        let previousCount = allDevices.count(where: \.isBooted)
        allDevices = listed
        devices = SimulatorCatalog.devices(from: Data(result.output.utf8))
        for udid in ownership.booted where transitions[udid] != "Booting" {
            if !listed.contains(where: { $0.udid == udid && $0.state != "Shutdown" }) { ownership.markShutdown(udid) }
        }

        if let refusal = capRefusal {
            let decision = SimulatorCap.decision(booting: nil, devices: listed, limit: SimulatorSettings.maximumRunning, bootOrder: ownership.booted)
            if listed.count(where: \.isBooted) >= previousCount, case let .refused(updated) = decision {
                capRefusal = updated
                if errorMessage == refusal.message { errorMessage = updated.message }
            } else {
                clearCapRefusal()
            }
        }
        return nil
    }

    func refuseBootIfAtCap(udid: String?) -> SimulatorCap.Refusal? {
        let decision = SimulatorCap.decision(booting: udid, devices: allDevices, limit: SimulatorSettings.maximumRunning, bootOrder: ownership.booted)
        guard case let .refused(refusal) = decision else { return nil }

        capRefusal = refusal
        errorMessage = refusal.message
        return refusal
    }

    func clearCapRefusal() {
        guard let capRefusal else { return }

        if isRemote { Task { await forward(.dismissCapRefusal) } }
        if errorMessage == capRefusal.message { errorMessage = nil }
        self.capRefusal = nil
    }

    @discardableResult
    func createDevice(for session: String) async -> String? {
        if let result = await forward(.create(session: session)) { return result.output.isEmpty ? nil : result.output }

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
        if liveUDID == nil { frames.clear() }
        await refresh()
        return udid
    }

    @discardableResult
    func boot(udid: String?, for session: String) async -> Result<String, SimulatorError> {
        if let result = await forward(.boot(udid: udid, session: session)) { return result.outcome }

        let task = Task { [previous = bootTask] in
            _ = await previous?.value
            return await performBoot(udid: udid, for: session)
        }
        bootTask = task
        return await task.value
    }

    private func performBoot(udid requested: String?, for session: String) async -> Result<String, SimulatorError> {
        errorMessage = nil
        if let error = await refresh() { return .failure(error) }

        let target = requested ?? selectedDevice(for: session)?.udid
        if let target { pick(udid: target, for: session) }
        if let refusal = refuseBootIfAtCap(udid: target) { return .failure(SimulatorError(refusal.message)) }

        let udid: String
        if let target {
            udid = target
        } else {
            guard let created = await createDevice(for: session) else {
                return .failure(SimulatorError(errorMessage ?? "Could not create a simulator"))
            }

            if let refusal = refuseBootIfAtCap(udid: created) {
                await delete(udid: created, for: session)
                let cleanupError = errorMessage.flatMap { $0 == refusal.message ? nil : $0 }
                let message = cleanupError.map { "\(refusal.message) \($0)" } ?? refusal.message
                return .failure(SimulatorError(message))
            }

            udid = created
        }

        let device = devices.first { $0.udid == udid }
        transitions[udid] = "Booting"
        defer { transitions[udid] = nil }

        if device?.isBooted != true {
            let booted = await SimctlRunner.run(arguments: ["simctl", "boot", udid])
            guard booted.status == 0 || booted.output.contains("current state: Booted") else {
                let message = "Could not boot the simulator. \(booted.output)"
                errorMessage = message
                await refresh()
                return .failure(SimulatorError(message))
            }

            if booted.status == 0, target == nil || device?.state == "Shutdown" { ownership.markBooted(udid) }
        }

        clearCapRefusal()
        let ready = await SimctlRunner.run(arguments: ["simctl", "bootstatus", udid], timeout: .seconds(180))
        if let error = await refresh() { return .failure(error) }
        guard ready.status == 0 else {
            let message = "The simulator did not finish booting. \(ready.output)"
            errorMessage = message
            return .failure(SimulatorError(message))
        }

        return .success(udid)
    }

    func shutdown(udid: String) async {
        guard await forward(.shutDown(udid: udid)) == nil else { return }

        errorMessage = nil
        transitions[udid] = "Shutting Down"
        defer { transitions[udid] = nil }

        let result = await SimctlRunner.run(arguments: ["simctl", "shutdown", udid])
        guard result.status == 0 || result.output.contains("current state: Shutdown") else {
            errorMessage = "Could not shut the simulator down. \(result.output)"
            await refresh()
            return
        }

        ownership.markShutdown(udid)
        screenSizes[udid] = nil
        await refresh()
    }

    func delete(udid: String, for session: String) async {
        guard await forward(.delete(udid: udid, session: session)) == nil else { return }
        guard ownership.canDelete(session: session, udid: udid) else {
            errorMessage = "Berth only deletes simulators it created for this session"
            return
        }

        transitions[udid] = "Deleting"
        defer { transitions[udid] = nil }

        let result = await SimctlRunner.run(arguments: ["simctl", "delete", udid])
        if result.status == 0 {
            ownership.markShutdown(udid)
        } else {
            errorMessage = "Could not delete the simulator. \(result.output)"
        }
        await refresh()
    }

    func pick(udid: String, for session: String) {
        guard ownership.sessionDevice(for: session) != udid else { return }

        ownership.claim(udid: udid, session: session, created: false)
        if liveUDID == nil { frames.clear() }
        if isRemote { Task { await forward(.pick(udid: udid, session: session)) } }
    }

    func refreshFrame(of udid: String) async {
        guard liveUDID == udid, let liveID, helper == nil, stream == nil else { return }

        await captureScreenshot(of: udid, liveID: liveID)
    }

    func showLive(of udid: String, scale: SimulatorScale) async {
        let connection = connection
        guard !Task.isCancelled, !isRemote || connection != nil else { return }

        stopStream()
        let liveID = UUID()
        self.liveID = liveID
        liveUDID = udid
        streamNote = nil
        helperFailed = false
        defer {
            if self.liveID == liveID { stopStream() }
        }

        await loadActiveDisplay(of: udid)
        guard self.liveID == liveID, !Task.isCancelled else { return }

        let activeDisplay = activeDisplays[udid]

        if let executable = helperExecutable {
            for attempt in 1...2 {
                let client = SimulatorHelperClient()
                helper = client
                let reason = await client.run(executable: executable, udid: udid, display: activeDisplay, on: connection) { event in
                    guard self.liveID == liveID else { return }

                    switch event {
                    case let .ready(points, _, surface, _):
                        if activeDisplay == nil {
                            screenSizes[udid] = points
                            activeHelper = client
                        }
                        frames.push(surface, rotation: activeDisplay?.rotation ?? 0)

                    case let .surface(surface):
                        frames.push(surface, rotation: activeDisplay?.rotation ?? 0)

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
                    streamNote = hasAXe && activeDisplay == nil && !isRemote ? "\(reason), so input and the live view use AXe." : "\(reason)."
                    break
                }

                try? await Task.sleep(for: .seconds(1))
                guard self.liveID == liveID, !Task.isCancelled else { return }
            }
        }

        // AXe streams one chosen screen at about one frame a second.
        if activeDisplay == nil, !isRemote, let axePath {
            Task { _ = await loadScreenSize(of: udid) }
            for attempt in 1...2 {
                let live = SimulatorStream()
                stream = live
                let reason = await live.run(executable: axePath, udid: udid, sink: frames, scale: scale == .fit ? 0.5 : 1)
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

    var hasActiveHelper: Bool { activeHelper?.isRunning == true }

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
        guard let mapped = BerthCore.SimulatorScreen.deviceTap(viewPoint: location, viewSize: viewSize, screenPoints: screen) else { return nil }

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
        guard !isInputBusy else { return }
        guard let screen = screenSizes[udid] else {
            if hasAXe { Task { _ = await loadScreenSize(of: udid) } }
            return
        }
        guard let from = BerthCore.SimulatorScreen.deviceTap(viewPoint: start, viewSize: viewSize, screenPoints: screen),
              let to = BerthCore.SimulatorScreen.deviceTap(viewPoint: end, viewSize: viewSize, screenPoints: screen)
        else {
            #if DEBUG
            if isStubbed { print("simulator snapshot click did not map to a device point") }
            #endif
            return
        }

        let backend = input
        guard backend.isAvailable else { return }

        #if DEBUG
        if isStubbed { print("simulator snapshot click device point \(from.x),\(from.y)") }
        #endif
        isInputBusy = true
        defer { isInputBusy = false }

        await backend.touch(phase: .down, x: from.x, y: from.y, device: udid)
        await backend.touch(phase: .up, x: to.x, y: to.y, device: udid)
    }

    func sendHome(to udid: String) async {
        let backend = input
        errorMessage = nil
        await backend.button(usagePage: 12, usage: 64, isDown: true, device: udid)
        await backend.button(usagePage: 12, usage: 64, isDown: false, device: udid)
    }

    func sendLock(to udid: String) async {
        let backend = input
        errorMessage = nil
        await backend.button(usagePage: 12, usage: 48, isDown: true, device: udid)
        await backend.button(usagePage: 12, usage: 48, isDown: false, device: udid)
    }

    func sendSiri(to udid: String) async {
        let backend = input
        errorMessage = nil
        await backend.button(usagePage: 12, usage: 207, isDown: true, device: udid)
        await backend.button(usagePage: 12, usage: 207, isDown: false, device: udid)
    }

    func saveScreenshot(of device: SimulatorDevice) async {
        errorMessage = nil
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = device.name.replacing("/", with: "-")
        let stem = "Simulator Screenshot - \(name) - \(formatter.string(from: .now))"
        let desktop = URL.desktopDirectory
        let saving = savingScreenshots
        let path = await Task.detached {
            var candidate = desktop.appending(path: stem + ".png").path
            var index = 2
            while saving.contains(candidate) || assertingOffMain({ FileManager.default.fileExists(atPath: candidate) }) {
                candidate = desktop.appending(path: "\(stem) (\(index)).png").path
                index += 1
            }
            return candidate
        }.value
        savingScreenshots.insert(path)
        defer { savingScreenshots.remove(path) }

        switch await writeScreenshot(of: device.udid, to: path, mask: "black") {
        case let .failure(error): errorMessage = error.message

        case .success:
            screenshotMessageTask?.cancel()
            screenshotMessage = "Saved \(path)"
            screenshotMessageTask = Task {
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { screenshotMessage = nil }
            }
        }
    }

    func writeScreenshot(of udid: String, to path: String, mask: String? = nil) async -> Result<String, SimulatorError> {
        if let result = await forward(.screenshot(udid: udid)) {
            guard let image = result.files[RemoteSimulatorResult.screenshotFile] else { return .failure(SimulatorError(result.error ?? "Could not save the screenshot")) }

            let isSaved = await Task.detached { (try? image.write(to: URL(filePath: path))) != nil }.value
            return isSaved ? .success(path) : .failure(SimulatorError("Could not save the screenshot"))
        }

        let options = ["--type=png"] + (mask.map { ["--mask=\($0)"] } ?? []) + [path]
        var result = await SimctlRunner.run(arguments: ["simctl", "io", udid, "screenshot"] + options)
        if result.status != 0, let display = await SimulatorDisplay.inUse(among: Self.displays(of: udid)) {
            result = await SimctlRunner.run(arguments: ["simctl", "io", udid, "screenshot", "--display=\(display.id)"] + options)
        }
        guard result.status == 0 else { return .failure(SimulatorError(result.output.isEmpty ? "Could not save the screenshot" : result.output)) }

        let exists = await Task.detached { assertingOffMain { FileManager.default.fileExists(atPath: path) } }.value
        guard exists else { return .failure(SimulatorError("simctl did not write the screenshot")) }

        return .success(path)
    }

    func toggleAppearance(of udid: String) async {
        guard await forward(.toggleAppearance(udid: udid)) == nil, changingAppearances.insert(udid).inserted else { return }

        defer { changingAppearances.remove(udid) }
        errorMessage = nil
        let result = await SimctlRunner.run(arguments: ["simctl", "ui", udid, "appearance"])
        guard result.status == 0, let appearance = SimulatorAppearance(rawValue: result.output.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            errorMessage = result.status == 0 || result.output.isEmpty ? "Could not read the simulator appearance" : result.output
            return
        }

        if case let .failure(error) = await Self.setAppearance(appearance == .light ? .dark : .light, of: udid) {
            errorMessage = error.message
            return
        }
        await refreshFrame(of: udid)
    }

    static func setAppearance(_ appearance: SimulatorAppearance, of udid: String) async -> Result<String, SimulatorError> {
        let result = await SimctlRunner.run(arguments: ["simctl", "ui", udid, "appearance", appearance.rawValue])
        guard result.status == 0 else { return .failure(SimulatorError(result.output.isEmpty ? "Could not set the simulator appearance" : result.output)) }

        let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return .success(output.isEmpty ? "Done" : output)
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

        guard case .success = await writeScreenshot(of: udid, to: path.path, mask: "black") else { return }

        let image = await Task.detached { CGImageSourceCreateWithURL(path as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }.value
        if self.liveID == liveID, !Task.isCancelled, let image { frames.push(image) }
    }
}

extension Store {
    var simulator: SimulatorModel { sessionTab?.remote?.connection.simulator ?? localSimulator }

    var isSimulatorAvailable: Bool {
        UserDefaults.standard.bool(forKey: SimulatorSettings.enabledKey) && simulator.hasSimctl
    }

    var bootedSimulatorDevice: SimulatorDevice? {
        guard shownPane == .simulator, let sessionTab,
              let device = simulator.selectedDevice(for: BrowserModel.key(of: sessionTab)),
              simulator.state(of: device) == "Booted"
        else { return nil }

        return device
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
