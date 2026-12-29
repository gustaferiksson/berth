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

    /// Returns why Tailscale could not serve the port. It waits for the user when the tailnet has serving turned off, and then prints the page that turns it on.
    static func serve(port: UInt16) async -> String? {
        guard let path = TailscaleServe.installPaths.first(where: FileManager.default.isExecutableFile) else { return "Tailscale is not installed." }

        return await Task.detached {
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(filePath: path)
            process.arguments = ["serve", "--bg", String(port)]
            process.standardOutput = output
            process.standardError = output
            guard (try? process.run()) != nil else { return "Tailscale could not be started." }

            DispatchQueue.global().asyncAfter(deadline: .now() + 15) { if process.isRunning { process.terminate() } }
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            assertingOffMain { process.waitUntilExit() }
            return process.terminationStatus == 0 ? nil : text.trimmingCharacters(in: .whitespacesAndNewlines)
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
        assertingOffMain { process.waitUntilExit() }
        return process.terminationStatus == 0 ? data : nil
    }
}
