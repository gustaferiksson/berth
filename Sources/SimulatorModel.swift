import AppKit
import BerthCore
import Foundation
import ImageIO
import os

nonisolated enum SimctlRunner {
    #if DEBUG
    nonisolated(unsafe) static var stub: (@Sendable ([String]) -> String?)?
    #endif

    static func run(executable: String = "/usr/bin/xcrun", arguments: [String], timeout: Duration = .seconds(30)) async -> (status: Int32, output: String) {
        #if DEBUG
        if let stub {
            guard let output = stub(arguments) else { return (1, "The stubbed simctl refuses \(arguments.joined(separator: " "))") }

            return (0, output)
        }
        #endif
        return await Task.detached { SimctlProcess(executable: executable, arguments: arguments, timeout: timeout).run() }.value
    }
}

private final nonisolated class SimctlProcess: @unchecked Sendable {
    let executable: String
    let arguments: [String]
    let timeout: Duration

    init(executable: String, arguments: [String], timeout: Duration) {
        self.executable = executable
        self.arguments = arguments
        self.timeout = timeout
    }

    func run() -> (status: Int32, output: String) {
        #if DEBUG
        dispatchPrecondition(condition: .notOnQueue(.main))
        #endif
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipes = [Pipe(), Pipe()]
        process.standardOutput = pipes[0]
        process.standardError = pipes[1]
        do {
            try process.run()
        } catch {
            return (-1, error.localizedDescription)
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
    private(set) var hasAXe = false
    var errorMessage: String?
    @ObservationIgnored let access = BrowserAccess(subject: .simulator)
    @ObservationIgnored let frames = SimulatorFrameSink()
    @ObservationIgnored var axeSearchPath = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin"]

    func detect() async {
        guard !hasSimctl else { return }

        let selected = await SimctlRunner.run(executable: "/usr/bin/xcode-select", arguments: ["-p"], timeout: .seconds(5))
        let developerDirectory = selected.output.trimmingCharacters(in: .whitespacesAndNewlines)
        hasSimctl = selected.status == 0 && FileManager.default.isExecutableFile(atPath: developerDirectory + "/usr/bin/simctl")
    }

    #if DEBUG
    func installStub(devices: [SimulatorDevice]) {
        hasSimctl = true
        axeSearchPath = []
        self.devices = devices
    }
    #endif

    func state(of device: SimulatorDevice) -> String {
        transitions[device.udid] ?? device.state
    }

    func selectedDevice(for session: String) -> SimulatorDevice? {
        ownership.sessionDevice(for: session).flatMap { udid in devices.first { $0.udid == udid } }
    }

    func refresh() async {
        hasAXe = axeSearchPath.contains { FileManager.default.isExecutableFile(atPath: $0 + "/axe") }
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

        let ready = await SimctlRunner.run(arguments: ["simctl", "bootstatus", udid, "-b"], timeout: .seconds(300))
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

    func captureScreenshot(of udid: String) async {
        let path = FileManager.default.temporaryDirectory.appending(path: "berth-simulator-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: path) }

        let result = await SimctlRunner.run(arguments: ["simctl", "io", udid, "screenshot", "--type=png", path.path])
        guard result.status == 0 else { return }

        let image = await Task.detached { CGImageSourceCreateWithURL(path as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }.value
        if let image { frames.push(image) }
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
