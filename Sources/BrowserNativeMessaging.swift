import BerthUI
import Foundation
import os

struct NativeHostManifest: Decodable {
    let name: String
    let path: String
    let type: String
    let allowedOrigins: [String]?

    enum CodingKeys: String, CodingKey {
        case name, path, type
        case allowedOrigins = "allowed_origins"
    }

    static func find(named name: String, extraDirectories: [URL] = []) -> (manifest: Self, url: URL)? {
        let support = URL.applicationSupportDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "dev.gustaf.berth"
        let browsers = ["Google/Chrome", "Chromium", "BraveSoftware/Brave-Browser", "Microsoft Edge", "Arc/User Data", "Vivaldi", "Mozilla"]
        let system = ["/Library/Google/Chrome", "/Library/Application Support/Chromium"].map { URL(filePath: $0) }
        let directories = extraDirectories + [support.appending(path: bundleID)] + browsers.map { support.appending(path: $0) } + system
        for directory in directories {
            let url = directory.appending(path: "NativeMessagingHosts").appending(path: "\(name).json")
            // swiftlint:disable:next blocking_io - a few tiny manifests read per native host launch from a synchronous WebKit delegate path
            guard let data = try? Data(contentsOf: url), let manifest = try? JSONDecoder().decode(Self.self, from: data), manifest.name == name, manifest.type == "stdio" else { continue }

            return (manifest, url)
        }
        return nil
    }
}

final nonisolated class NativeMessagingHost: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errorOutput = Pipe()
    private let errorTail = OSAllocatedUnfairLock(initialState: Data())
    var onMessage: (@Sendable (Data) -> Void)?
    var onExit: (@Sendable (Int32) -> Void)?

    init(executable: URL, origin: String) throws {
        process.executableURL = executable
        process.arguments = [origin]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errorOutput
        errorOutput.fileHandleForReading.readabilityHandler = { [errorTail] handle in
            let chunk = handle.availableData
            errorTail.withLock { $0 = Data(($0 + chunk).suffix(2000)) }
        }
        process.terminationHandler = { [weak self, errorTail, errorOutput] process in
            errorOutput.fileHandleForReading.readabilityHandler = nil
            let rest = (try? errorOutput.fileHandleForReading.readToEnd()) ?? Data()
            errorTail.withLock { $0 = Data(($0 + rest).suffix(2000)) }
            self?.onExit?(process.terminationStatus)
        }
        try process.run()
        let handle = output.fileHandleForReading
        Thread.detachNewThread { [weak self] in
            var buffer = Data()
            while case let chunk = handle.availableData, !chunk.isEmpty {
                buffer.append(chunk)
                while buffer.count >= 4 {
                    let length = Int(buffer.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
                    guard buffer.count >= 4 + length else { break }

                    let body = buffer.subdata(in: 4..<(4 + length))
                    buffer = Data(buffer.dropFirst(4 + length))
                    self?.onMessage?(body)
                }
            }
        }
    }

    var stderr: String {
        errorTail.withLock { String(decoding: $0, as: UTF8.self) }.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func send(_ message: Any) throws {
        let body = try JSONSerialization.data(withJSONObject: message, options: [.fragmentsAllowed])
        var length = UInt32(body.count)
        try input.fileHandleForWriting.write(contentsOf: Data(bytes: &length, count: 4) + body)
    }

    func stop() {
        onMessage = nil
        onExit = nil
        errorOutput.fileHandleForReading.readabilityHandler = nil
        if process.isRunning { process.terminate() }
    }
}
