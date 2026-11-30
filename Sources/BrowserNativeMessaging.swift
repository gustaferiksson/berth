import Foundation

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
        let directories = extraDirectories + [support.appending(path: bundleID)] + browsers.map { support.appending(path: $0) }
        for directory in directories {
            let url = directory.appending(path: "NativeMessagingHosts").appending(path: "\(name).json")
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
    var onMessage: (@Sendable (Data) -> Void)?
    var onExit: (@Sendable (Int32) -> Void)?

    init(executable: URL, origin: String) throws {
        process.executableURL = executable
        process.arguments = [origin]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] process in self?.onExit?(process.terminationStatus) }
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

    func send(_ message: Any) throws {
        let body = try JSONSerialization.data(withJSONObject: message, options: [.fragmentsAllowed])
        var length = UInt32(body.count)
        try input.fileHandleForWriting.write(contentsOf: Data(bytes: &length, count: 4) + body)
    }

    func stop() {
        onMessage = nil
        onExit = nil
        if process.isRunning { process.terminate() }
    }
}
