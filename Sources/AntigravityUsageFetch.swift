import BerthCore
import Darwin
import Dispatch
import Foundation

nonisolated enum AntigravityUsageFetch {
    static func fetch() async -> AntigravityUsage? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let usage = run()
                continuation.resume(returning: usage)
            }
        }
    }

    private static func run() -> AntigravityUsage? {
        let process = Process()
        let pipe = Pipe()
        let finished = DispatchGroup()
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = ["-ilc", "agy usage"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        finished.enter()
        process.terminationHandler = { _ in finished.leave() }
        do {
            try process.run()
        } catch {
            finished.leave()
            return nil
        }

        let deadline = DispatchTime.now() + .seconds(20)
        let handle = pipe.fileHandleForReading
        defer { try? handle.close() }
        guard let output = readOutput(from: handle.fileDescriptor, until: deadline), finished.wait(timeout: deadline) == .success else {
            let pid = process.processIdentifier
            if killpg(pid, SIGTERM) != 0, process.isRunning { process.terminate() }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .seconds(1)) {
                if killpg(pid, SIGKILL) != 0, process.isRunning { kill(pid, SIGKILL) }
            }
            return nil
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }

        return AntigravityUsage.parse(String(decoding: output, as: UTF8.self), at: .now)
    }

    private static func readOutput(from fileDescriptor: Int32, until deadline: DispatchTime) -> Data? {
        var descriptor = pollfd(fd: fileDescriptor, events: Int16(POLLIN), revents: 0)
        var buffer = [UInt8](repeating: 0, count: 16_384)
        var output = Data()

        while true {
            let now = DispatchTime.now()
            guard now < deadline else { return nil }

            let remaining = deadline.uptimeNanoseconds - now.uptimeNanoseconds
            let milliseconds = Int32((remaining + 999_999) / 1_000_000)
            let ready = poll(&descriptor, 1, milliseconds)
            if ready < 0, errno == EINTR { continue }
            guard ready > 0 else { return nil }

            let count = buffer.withUnsafeMutableBytes { read(fileDescriptor, $0.baseAddress, $0.count) }
            if count == 0 { return output }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return nil }

            output.append(contentsOf: buffer.prefix(count))
        }
    }
}
