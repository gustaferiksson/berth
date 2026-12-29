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
    private static var running: [UUID: SimulatorHelperClient] = [:]

    private let writer = DispatchQueue(label: "dev.gustaf.berth.simhelper.input", qos: .userInteractive)
    private var stopped = false
    private var input: FileHandle?
    private var process: Process?
    private var events: AsyncStream<Event>.Continuation?
    private var ready: Event?
    private var followers: [UUID: AsyncStream<Event>.Continuation] = [:]
    private var leader: SimulatorHelperClient?
    private var remote: (connection: MachineConnection, stream: UInt32, decoder: SimulatorVideoDecoder)?
    private var remoteScreen: (points: CGSize, scale: Double)?
    private(set) var spawnTime: ContinuousClock.Instant?
    var pid: pid_t? { process?.processIdentifier }
    var isRunning: Bool { remote != nil || leader?.isRunning == true || process?.isRunning == true }

    func run(executable: URL, udid: String, display: SimulatorDisplay? = nil, on connection: MachineConnection? = nil, receive: (Event) -> Void) async -> String? {
        if let connection { return await watch(udid, on: connection, receive: receive) }
        guard let device = UUID(uuidString: udid) else { return "The simulator identifier is invalid" }

        while let other = Self.running[device] {
            guard !stopped, !Task.isCancelled else { return nil }

            await follow(other, receive: receive)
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
        Self.running[device] = self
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
            if case .ready = event {
                startup.cancel()
                ready = event
            }
            if case let .surface(surface) = event, case let .ready(points, scale, _, receivedAt) = ready {
                ready = .ready(points: points, scale: scale, surface: surface, receivedAt: receivedAt)
            }
            receive(event)
            for follower in followers.values { follower.yield(event) }
        }
        startup.cancel()
        stop()
        await Task.detached { process.waitUntilExit() }.value
        if Self.running[device] === self { Self.running[device] = nil }

        return Task.isCancelled ? nil : reason
    }

    // A device takes one helper at a time, so a second view of it shares the first one's until that ends.
    private func follow(_ leader: SimulatorHelperClient, receive: (Event) -> Void) async {
        guard !leader.stopped else {
            try? await Task.sleep(for: .milliseconds(20))
            return
        }

        let id = UUID()
        let (notices, events) = AsyncStream.makeStream(of: Event.self)
        self.events = events
        self.leader = leader
        leader.followers[id] = events
        if let ready = leader.ready { events.yield(ready) }
        for await event in notices { receive(event) }
        leader.followers[id] = nil
        self.leader = nil
        self.events = nil
    }

    private func watch(_ udid: String, on connection: MachineConnection, receive: (Event) -> Void) async -> String? {
        guard !stopped, !Task.isCancelled else { return nil }
        guard let stream = connection.openScreen(of: udid, for: self) else { return "\(connection.machine.name) is not connected" }

        let (notices, events) = AsyncStream.makeStream(of: Event.self)
        self.events = events
        remote = (connection, stream, SimulatorVideoDecoder())
        var reason = "The helper stopped"
        var shown: UInt32 = 0
        for await event in notices {
            guard !Task.isCancelled, self.events != nil else { break }

            if case let .ended(message) = event {
                reason = message
                break
            }
            receive(event)
            shown += 1
            connection.send(.simulatorShown(stream: stream, sequence: shown))
        }
        stop()
        return Task.isCancelled ? nil : reason
    }

    func receive(points: CGSize, scale: Double) {
        guard points.width > 0, points.height > 0 else { return }

        remoteScreen = (points, scale)
    }

    func receive(_ frame: SimulatorVideoFrame) {
        guard let events, let remote, let screen = remoteScreen else { return }

        remote.decoder.decode(frame) { surface in
            guard let surface else {
                events.yield(.ended("The screen could not be decoded"))
                return
            }

            events.yield(frame.sequence == 1 ? .ready(points: screen.points, scale: screen.scale, surface: surface, receivedAt: .now) : .surface(surface))
        }
    }

    func end(_ reason: String) {
        events?.yield(.ended(reason))
    }

    func send(_ command: SimulatorHelperProtocol.Command) {
        if let leader { return leader.send(command) }
        if let remote { return remote.connection.send(.simulatorInput(stream: remote.stream, line: command.line)) }
        guard let input else { return }

        let line = Data((command.line + "\n").utf8)
        writer.async { try? input.write(contentsOf: line) }
    }

    func stop() {
        stopped = true
        events?.finish()
        events = nil
        for follower in followers.values { follower.finish() }
        if let remote {
            self.remote = nil
            remote.decoder.stop()
            remote.connection.closeScreen(remote.stream)
        }
        guard let input, let process else { return }

        self.input = nil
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
