import BerthUI
import Foundation
import UserNotifications

nonisolated enum BrowserExtensionShims {
    static let fileName = "berth-chrome-shims.js"
    static let workerName = "berth-chrome-worker.js"
    static let notificationBridge = "dev.gustaf.berth.notifications"

    static var script: String? {
        // swiftlint:disable:next blocking_io - only reached from stage, which runs in Task.detached
        Bundle.main.url(forResource: "chrome-shims", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    static var stagingRoot: URL {
        URL.cachesDirectory.appending(path: Bundle.main.bundleIdentifier ?? "dev.gustaf.berth").appending(path: "extension-staging")
    }

    @MainActor
    static func notify(_ message: Any, from extensionName: String?) {
        guard let options = message as? [String: String], let body = options["message"] else { return }

        let content = UNMutableNotificationContent()
        content.title = options["title"] ?? extensionName ?? "Extension"
        content.body = body
        if Snapshot.output != nil {
            print("extension notification \(content.title) | \(body)")
            return
        }

        NeedsYouAlerts.post(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    static func stage(_ source: URL, into directory: URL) throws -> URL {
        guard let script else { throw BrowserExtensionError("The Chrome compatibility script is missing from the app.") }

        let files = FileManager.default
        try? files.removeItem(at: directory)
        try files.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        if source.pathExtension.lowercased() == "zip" {
            try files.createDirectory(at: directory, withIntermediateDirectories: false)
            let unzip = Process()
            unzip.executableURL = URL(filePath: "/usr/bin/ditto")
            unzip.arguments = ["-x", "-k", source.path, directory.path]
            try unzip.run()
            // swiftlint:disable:next blocking_io - only reached from stage, which runs in Task.detached
            unzip.waitUntilExit()
            guard unzip.terminationStatus == 0 else { throw BrowserExtensionError("The extension archive could not be unpacked.") }
        } else {
            try files.copyItem(at: source, to: directory)
        }

        let manifestURL = directory.appending(path: "manifest.json")
        // swiftlint:disable:next blocking_io - only reached from stage, which runs in Task.detached
        guard var manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any] else {
            throw BrowserExtensionError("The extension manifest is not a JSON object.")
        }

        try script.write(to: directory.appending(path: fileName), atomically: true, encoding: .utf8)
        if var background = manifest["background"] as? [String: Any] {
            if let worker = background["service_worker"] as? String {
                let literal = try String(decoding: JSONSerialization.data(withJSONObject: [fileName, worker]), as: UTF8.self)
                let wrapper = background["type"] as? String == "module"
                    ? "import \"./\(fileName)\";\nimport \"./\(worker)\";\n"
                    : "importScripts(...\(literal));\n"
                try wrapper.write(to: directory.appending(path: workerName), atomically: true, encoding: .utf8)
                background["service_worker"] = workerName
            }
            if let scripts = background["scripts"] as? [String] { background["scripts"] = [fileName] + scripts }
            manifest["background"] = background
        }
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)
        return directory
    }
}
