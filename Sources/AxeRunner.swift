import Foundation
import os

actor AxeRunner {
    private var busy: Set<String> = []
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]
    // AppKit calls the quit teardown synchronously on the main actor.
    private nonisolated let warmBatches = OSAllocatedUnfairLock(initialState: [String: WarmBatch]())

    static func locate(in searchPath: [String]) -> String? {
        searchPath.map { $0 + "/axe" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func run(executable: String, udid: String, arguments: [String], stdin: Data? = nil) async -> (status: Int32, output: String) {
        await acquire(udid)
        defer { release(udid) }

        var result = await SimctlRunner.run(executable: executable, arguments: arguments, stdin: stdin)
        for _ in 0..<3 where result.status != 0 && result.output.contains("remote automation session") {
            try? await Task.sleep(for: .seconds(4))
            result = await SimctlRunner.run(executable: executable, arguments: arguments, stdin: stdin)
        }
        return result
    }

    func batch(executable: String, udid: String, steps: [String]) async -> (status: Int32, output: String) {
        await acquire(udid)
        defer {
            warmBatches.withLock { $0[udid]?.replenish(executable: executable, udid: udid) }
            release(udid)
        }

        let spare = warmBatches.withLock { batches in
            let spare = batches[udid]?.spare
            batches[udid]?.spare = nil
            return spare
        }
        let arguments = ["batch", "--stdin", "--udid", udid]
        let stdin = Data((steps.joined(separator: "\n") + "\n").utf8)
        var result = if let spare, spare.process.isRunning {
            await Task.detached { spare.run(stdin: stdin) }.value
        } else {
            await SimctlRunner.run(executable: executable, arguments: arguments, stdin: stdin)
        }
        for _ in 0..<3 where result.status != 0 && result.output.contains("remote automation session") {
            try? await Task.sleep(for: .seconds(4))
            result = await SimctlRunner.run(executable: executable, arguments: arguments, stdin: stdin)
        }
        return result
    }

    nonisolated func warmUp(executable: String, udid: String) {
        warmBatches.withLock { $0[udid, default: WarmBatch()].replenish(executable: executable, udid: udid) }
    }

    nonisolated func coolDown(udid: String) {
        let process = warmBatches.withLock { $0.removeValue(forKey: udid)?.spare?.process }
        guard let process, process.isRunning else { return }

        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    private func acquire(_ udid: String) async {
        guard !busy.insert(udid).inserted else { return }

        await withCheckedContinuation { waiting[udid, default: []].append($0) }
    }

    private func release(_ udid: String) {
        guard !(waiting[udid] ?? []).isEmpty else {
            busy.remove(udid)
            return
        }

        waiting[udid]?.removeFirst().resume()
    }
}

private nonisolated struct WarmBatch: Sendable {
    var spare: BatchProcess?

    mutating func replenish(executable: String, udid: String) {
        guard spare?.process.isRunning != true else { return }

        spare = try? BatchProcess(executable: executable, udid: udid)
    }
}

private nonisolated struct BatchProcess: Sendable {
    let process = Process()
    private let input = Pipe()
    private let readers = DispatchGroup()
    private let collected = OSAllocatedUnfairLock(initialState: [Data(), Data()])

    init(executable: String, udid: String) throws {
        process.executableURL = URL(filePath: executable)
        process.arguments = ["batch", "--stdin", "--udid", udid]
        process.standardInput = input
        let pipes = [Pipe(), Pipe()]
        process.standardOutput = pipes[0]
        process.standardError = pipes[1]
        try process.run()

        try? input.fileHandleForReading.close()
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        for (index, handle) in pipes.map(\.fileHandleForReading).enumerated() {
            DispatchQueue.global().async(group: readers) { [collected] in
                let data = handle.readDataToEndOfFile()
                collected.withLock { $0[index] = data }
            }
        }
    }

    func run(stdin: Data) -> (status: Int32, output: String) {
        let timedOut = OSAllocatedUnfairLock(initialState: false)
        let timer = DispatchWorkItem { [process] in
            guard process.isRunning else { return }

            timedOut.withLock { $0 = true }
            kill(process.processIdentifier, SIGKILL)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: timer)
        let writer = input.fileHandleForWriting
        DispatchQueue.global().async {
            try? writer.write(contentsOf: stdin)
            try? writer.close()
        }
        process.waitUntilExit()
        timer.cancel()
        _ = readers.wait(timeout: .now() + 2)
        if timedOut.withLock({ $0 }) { return (-2, "Timed out after 30 seconds") }

        let text = collected.withLock { $0 }.map { String(decoding: $0, as: UTF8.self) }
        guard process.terminationStatus != 0 else { return (0, text[0]) }

        return (process.terminationStatus, (text[0] + text[1]).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
