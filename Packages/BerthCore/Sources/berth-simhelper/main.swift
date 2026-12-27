import BerthCore
import CoreGraphics
import Darwin
import Dispatch
import Foundation

struct HelperFailure: Error {
    let reason: String

    init(_ reason: String) {
        self.reason = reason
    }
}

private struct Arguments {
    enum Mode {
        case server(service: String)
        case display(service: String, screen: SimulatorScreenGeometry)
        case probe(SimulatorProbe, point: CGPoint?)
    }

    let udid: UUID
    let mode: Mode

    init(_ args: [String]) throws {
        let usage = "Usage: berth-simhelper --udid <UDID> --service <mach service name> [--display <pixel width> <pixel height> <scale>]"
        guard args.count >= 4, args[0] == "--udid", let udid = UUID(uuidString: args[1]) else {
            throw HelperFailure(usage)
        }

        self.udid = udid
        switch args[2] {
        case "--service" where args.count == 4:
            mode = .server(service: args[3])

        case "--service" where args.count == 8 && args[4] == "--display":
            guard let width = Double(args[5]), let height = Double(args[6]), let scale = Double(args[7]) else { throw HelperFailure(usage) }

            mode = try .display(service: args[3], screen: SimulatorScreenGeometry(pixels: CGSize(width: width, height: height), scale: scale))

        case "--probe":
            guard let probe = SimulatorProbe(rawValue: args[3]), args.count == 4 || args.count == 6 else {
                throw HelperFailure("Usage: berth-simhelper --udid <UDID> --probe tap|drag|idle [x y]")
            }

            var point: CGPoint?
            if args.count == 6 {
                guard let x = SimulatorHelperProtocol.coordinate(args[4][...]), let y = SimulatorHelperProtocol.coordinate(args[5][...]) else {
                    throw HelperFailure("Invalid probe coordinates")
                }

                point = CGPoint(x: x, y: y)
            }
            mode = .probe(probe, point: point)

        default:
            throw HelperFailure(usage)
        }
    }
}

private let protocolOutput = dup(STDOUT_FILENO)
private let outputLock = NSLock()

func writeLine(_ line: String) {
    outputLock.withLock { writeOutput(line) }
}

private func writeOutput(_ line: String) {
    let bytes = Array((line + "\n").utf8)
    bytes.withUnsafeBufferPointer { buffer in
        guard let address = buffer.baseAddress else { return }

        var offset = 0
        while offset < buffer.count {
            let count = write(protocolOutput, address + offset, buffer.count - offset)
            if count > 0 {
                offset += count
            } else if count == 0 || errno != EINTR {
                exit(errno == EPIPE ? 0 : 1)
            }
        }
    }
}

func writeNotice(_ notice: SimulatorHelperProtocol.Notice) {
    writeLine(notice.line)
}

func writeDiagnostic(_ message: String) {
    fputs(message + "\n", stderr)
}

func fail(_ error: any Error) -> Never {
    let notice = SimulatorHelperProtocol.Notice.error((error as? HelperFailure)?.reason ?? error.localizedDescription)
    return outputLock.withLock {
        writeOutput(notice.line)
        exit(1)
    }
}

func uptimeMilliseconds() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000
}

private func watchState(_ device: NSObject) -> any DispatchSourceTimer {
    let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "berth.simhelper.state", autoreleaseFrequency: .workItem))
    timer.schedule(deadline: .now() + .seconds(1), repeating: .seconds(1))
    timer.setEventHandler {
        do {
            try CoreSimulatorDevice.requireBooted(device)
        } catch {
            fail(error)
        }
    }
    timer.activate()
    return timer
}

private func readCommands(hid: SimulatorHID?) throws {
    while let line = readLine() {
        guard let hid else { continue }

        try autoreleasepool {
            guard let command = SimulatorHelperProtocol.Command(line: line) else {
                throw HelperFailure("Invalid simulator input command")
            }

            try hid.send(command)
        }
    }
}

private func runServer(service: String, device: NSObject, screen: SimulatorScreenGeometry, frames: SimulatorFrames, hid: SimulatorHID?) throws {
    let surfaceService = try SurfaceService(name: service, frames: frames)
    try CoreSimulatorDevice.requireBooted(device)
    frames.publishReady(screen)
    try withExtendedLifetime(surfaceService) { try readCommands(hid: hid) }
}

private func run() async throws {
    let arguments = try Arguments(Array(CommandLine.arguments.dropFirst()))
    let start = uptimeMilliseconds()
    let device = try CoreSimulatorDevice.attach(udid: arguments.udid)
    let timer = watchState(device)
    defer { timer.cancel() }

    // Indigo touches crash backboardd on a device with two screens, so this mode opens no HID client.
    if case let .display(service, screen) = arguments.mode {
        let frames = try SimulatorFrames(device: device, nativePixels: screen.pixels, probing: false)
        try runServer(service: service, device: device, screen: screen, frames: frames, hid: nil)
        return
    }

    let screen = try SimulatorScreenGeometry(device: device)
    let hidStart = uptimeMilliseconds()
    let hid = try SimulatorHID(device: device, screen: screen)
    let hidAttachTime = uptimeMilliseconds() - hidStart
    let probing = if case .probe = arguments.mode { true } else { false }
    let frames = try SimulatorFrames(device: device, nativePixels: screen.pixels, probing: probing)
    let warmStart = uptimeMilliseconds()
    let warm = try await hid.warmUp()

    switch arguments.mode {
    case .display: break

    case let .server(service):
        try runServer(service: service, device: device, screen: screen, frames: frames, hid: hid)

    case let .probe(probe, point):
        writeLine(String(format: "attach ms %.2f", warmStart - start))
        writeLine(String(format: "HID client connect ms %.2f", hidAttachTime))
        writeLine("warm-up HID ack ms \(SimulatorProbe.statistics(warm))")
        try await Task.sleep(for: .milliseconds(1500))
        let changed = frames.samples(from: warmStart, through: uptimeMilliseconds()).count(where: \.changed)
        writeLine("warm-up changed frame callbacks \(changed)")
        try await probe.run(hid: hid, frames: frames, screen: screen.points, point: point)
    }
}

guard protocolOutput >= 0, dup2(STDERR_FILENO, STDOUT_FILENO) >= 0 else {
    writeDiagnostic("Could not configure simulator helper output")
    exit(1)
}

_ = fcntl(protocolOutput, F_SETFD, FD_CLOEXEC)
signal(SIGPIPE, SIG_IGN)
signal(SIGTERM, SIG_DFL)
do {
    try await run()
    exit(0)
} catch {
    fail(error)
}
