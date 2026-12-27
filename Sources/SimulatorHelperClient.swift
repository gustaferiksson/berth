import BerthCore
import BerthUI
import Darwin
import Dispatch
import Foundation
import IOSurface

final class SimulatorHelperClient {
    nonisolated enum Event: Sendable {
        case ready(points: CGSize, scale: Double, surface: IOSurface, receivedAt: ContinuousClock.Instant)
        case surface(IOSurface)
        case frame(receivedAt: ContinuousClock.Instant)
        case ended(String)
    }

    static let executable = (Bundle.main.url(forAuxiliaryExecutable: "berth-simhelper")
        ?? Bundle.main.executableURL?.deletingLastPathComponent().appending(path: "berth-simhelper"))
        .flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil }
    private static var running: [UUID: Process] = [:]

    private let writer = DispatchQueue(label: "dev.gustaf.berth.simhelper.input", qos: .userInteractive)
    private var stopped = false
    private var input: FileHandle?
    private var process: Process?
    private var events: AsyncStream<Event>.Continuation?
    private(set) var spawnTime: ContinuousClock.Instant?
    var pid: pid_t? { process?.processIdentifier }
    var isRunning: Bool { process?.isRunning == true }

    func run(executable: URL, udid: String, display: SimulatorDisplay? = nil, receive: (Event) -> Void) async -> String? {
        guard let device = UUID(uuidString: udid) else { return "The simulator identifier is invalid" }

        while Self.running[device]?.isRunning == true {
            guard !stopped, !Task.isCancelled else { return nil }

            try? await Task.sleep(for: .milliseconds(20))
        }
        guard !stopped, !Task.isCancelled else { return nil }

        let service = "dev.gustaf.berth.simhelper." + UUID().uuidString
        let process = Process()
        process.executableURL = executable
        let displayArguments = display.map { ["--display", "\($0.pixels.width)", "\($0.pixels.height)", "\($0.scale)"] } ?? []
        process.arguments = ["--udid", udid, "--service", service] + displayArguments
        var environment = ProcessInfo.processInfo.environment
        environment["CFFIXED_USER_HOME"] = nil
        environment["HOME"] = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? environment["HOME"]
        process.environment = environment
        let stdin = Pipe()
        let stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice

        let input = stdin.fileHandleForWriting
        guard fcntl(input.fileDescriptor, F_SETFD, FD_CLOEXEC) == 0,
              fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { return "The helper’s input pipe could not be configured" }

        spawnTime = .now
        do {
            try process.run()
        } catch {
            return "The helper could not start"
        }

        self.process = process
        self.input = input
        Self.running[device] = process
        let (notices, events) = AsyncStream.makeStream(of: Event.self)
        self.events = events
        DispatchQueue.global(qos: .userInteractive).async {
            Self.read(stdout.fileHandleForReading, service: service, events: events)
        }
        let startup = Task {
            try await Task.sleep(for: .seconds(15))
            events.yield(.ended("The helper did not become ready"))
        }

        var reason = "The helper stopped"
        for await event in notices {
            guard !Task.isCancelled, self.events != nil else { break }

            if case let .ended(message) = event {
                reason = message
                break
            }
            if case .ready = event { startup.cancel() }
            receive(event)
        }
        startup.cancel()
        stop()
        await Task.detached { process.waitUntilExit() }.value
        if Self.running[device] === process { Self.running[device] = nil }

        return Task.isCancelled ? nil : reason
    }

    func send(_ command: SimulatorHelperProtocol.Command) {
        guard let input else { return }

        let line = Data((command.line + "\n").utf8)
        writer.async { try? input.write(contentsOf: line) }
    }

    func stop() {
        stopped = true
        guard let input, let process else { return }

        self.input = nil
        events?.finish()
        events = nil
        writer.async {
            try? input.close()
            if process.isRunning { kill(process.processIdentifier, SIGTERM) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    private nonisolated static func read(_ handle: FileHandle, service: String, events: AsyncStream<Event>.Continuation) {
        defer { events.finish() }

        var pending = Data()
        while true {
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }

            pending.append(chunk)
            while let newline = pending.firstIndex(of: 10) {
                let receivedAt = ContinuousClock.now
                let line = String(decoding: pending[..<newline], as: UTF8.self)
                pending.removeSubrange(...newline)
                guard let notice = SimulatorHelperProtocol.Notice(line: line) else {
                    events.yield(.ended("The helper sent an invalid notice"))
                    return
                }

                do {
                    switch notice {
                    case let .ready(width, height, scale):
                        let surface = try SimulatorSurfacePort.lookup(service: service)
                        events.yield(.ready(points: CGSize(width: width, height: height), scale: scale, surface: surface, receivedAt: receivedAt))

                    case .surface:
                        let surface = try SimulatorSurfacePort.lookup(service: service)
                        events.yield(.surface(surface))

                    case .frame:
                        events.yield(.frame(receivedAt: receivedAt))

                    case let .error(reason):
                        events.yield(.ended(reason))
                        return
                    }
                } catch {
                    events.yield(.ended((error as? SimulatorError)?.message ?? error.localizedDescription))
                    return
                }
            }
        }
    }
}
