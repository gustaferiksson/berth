import BerthCore
import Foundation

enum TailscaleDetection {
    enum Result: Equatable {
        case address(String)
        case notServing
        case notInstalled
    }

    static func detect(port: UInt16) async -> Result {
        #if DEBUG
        if let stub = UserDefaults.standard.string(forKey: "snapshotTailscale") {
            if stub == "missing" { return .notInstalled }
            return stub.hasPrefix("wss://") ? .address(stub) : .notServing
        }
        #endif
        guard let path = TailscaleServe.installPaths.first(where: FileManager.default.isExecutableFile) else { return .notInstalled }

        return await Task.detached {
            guard let json = serveStatus(at: path), let address = TailscaleServe.address(inServeStatus: json, proxying: port) else { return Result.notServing }

            return .address(address)
        }.value
    }

    private nonisolated static func serveStatus(at path: String) -> Data? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: path)
        process.arguments = ["serve", "status", "--json"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }

        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if process.isRunning { process.terminate() } }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        // swiftlint:disable:next blocking_io - runs inside the Task.detached in detect
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }
}
