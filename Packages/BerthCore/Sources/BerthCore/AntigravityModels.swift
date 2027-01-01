import Foundation

public struct HarnessModel: Codable, Sendable, Hashable {
    public let slug: String
    public let title: String

    public init(slug: String, title: String) {
        self.slug = slug
        self.title = title
    }
}

public enum AntigravityModels {
    private static let windows = [("gemini", 1_000_000), ("claude", 200_000)]

    public static func window(for model: String) -> Int? {
        windows.first { model.hasPrefix($0.0) }?.1
    }

    public static func parseCatalog(_ output: String) -> [HarnessModel] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let columns = line.split(separator: "\t", maxSplits: 1)
            guard columns.count == 2, columns[0].wholeMatch(of: /[A-Za-z0-9._-]+/) != nil else { return nil }

            return HarnessModel(slug: String(columns[0]), title: String(columns[1]))
        }
    }

    public static func catalog() async -> [HarnessModel] {
        await onBlockingThread {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(filePath: "/bin/zsh")
            process.arguments = ["-ilc", "agy models"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return [] }

            let watchdog = DispatchWorkItem { process.terminate() }
            DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: watchdog)
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            watchdog.cancel()
            return parseCatalog(String(decoding: data, as: UTF8.self))
        }
    }

    static func context(for summary: SessionSummary) -> RemoteContext? {
        guard let context = summary.context else { return nil }

        return RemoteContext(model: context.model, tokens: context.tokens, window: context.window, date: summary.lastActivity, compactions: 0, lastCompaction: nil)
    }
}
