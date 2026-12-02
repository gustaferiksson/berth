import Foundation

enum RecordedTasks {
    static let mainTailBytes = 16 << 20

    // Only needed while a subagent runs, since an idle main session has no foreground command of its own. Claude Code writes a task's id to a transcript only when the task goes to the background, so a command that is still running in the foreground (a subagent's, or a Code Mode script's) never has its id recorded
    static func ids(in candidates: [String], transcript: URL, since: Date) -> Set<String> {
        var found: Set<String> = []
        for log in [tail(of: transcript)].compactMap(\.self) + subagentLogs(of: transcript, since: since) {
            found.formUnion(candidates.filter { log.range(of: Data($0.utf8)) != nil })
            if found.count == candidates.count { break }
        }
        return found
    }

    private static func tail(of transcript: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: transcript), let size = try? handle.seekToEnd() else { return nil }

        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: size > UInt64(mainTailBytes) ? size - UInt64(mainTailBytes) : 0)) != nil else { return nil }

        return try? handle.readToEnd()
    }

    private static func subagentLogs(of transcript: URL, since: Date) -> [Data] {
        let folder = transcript.deletingPathExtension().appending(path: "subagents")
        let logs = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return logs.filter { $0.pathExtension == "jsonl" && ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) >= since }
            .compactMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }
    }
}
