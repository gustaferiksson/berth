import BerthCore
import Foundation
import ImageIO

final class SimulatorStream {
    private(set) var received = 0
    private(set) var decoded = 0
    private var lastReceived = ContinuousClock.now
    private var process: Process?

    /// Returns why the stream ended, or nil when the calling task was cancelled.
    func run(executable: String, udid: String, sink: SimulatorFrameSink, scale: Double = 0.5) async -> String? {
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = ["stream-video", "--udid", udid, "--format", "mjpeg", "--fps", "10", "--scale", String(format: "%g", scale)]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        let (ended, finish) = AsyncStream.makeStream(of: String.self)
        process.terminationHandler = { _ in finish.yield("The live view stopped") }
        do {
            try process.run()
        } catch {
            return "The live view could not start"
        }

        self.process = process
        received = 0
        decoded = 0
        lastReceived = .now
        DispatchQueue.global().async {
            Self.read(pipe.fileHandleForReading) { image in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard self.process === process else { return }

                        self.received += 1
                        self.lastReceived = .now
                        guard let image else { return }

                        self.decoded += 1
                        sink.push(image)
                    }
                }
            }
            finish.yield("The live view ended")
        }
        let watchdog = Task {
            // swiftlint:disable:next polling_loop - a stalled stream sends nothing to observe; runs only while the live view streams
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard ContinuousClock.now - lastReceived > .seconds(15) else { continue }

                finish.yield("The live view stalled")
                return
            }
        }
        var events = ended.makeAsyncIterator()
        let reason = await events.next()
        watchdog.cancel()
        stop()
        return Task.isCancelled ? nil : reason
    }

    func stop() {
        guard let process else { return }

        self.process = nil
        guard process.isRunning else { return }

        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    /// Calls deliver once per frame part: with the decoded image, or nil when its bytes equal the previous frame.
    private nonisolated static func read(_ handle: FileHandle, deliver: @Sendable (CGImage?) -> Void) {
        var parser = MJPEGFrames()
        var previous: Data?
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { return }

            for frame in parser.append(chunk) {
                guard frame != previous else {
                    deliver(nil)
                    continue
                }

                previous = frame
                deliver(CGImageSourceCreateWithData(frame as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            }
        }
    }
}
