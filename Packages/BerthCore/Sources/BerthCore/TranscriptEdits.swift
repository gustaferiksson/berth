import Foundation

public struct TranscriptEdits: Sendable {
    static let tools = ["Edit", "Write", "MultiEdit", "NotebookEdit"]
    static let toolNames = tools.map { Array(#""name":"\#($0)""#.utf8) }
    static let toolUse = Array(#""type":"tool_use""#.utf8)
    static let sidechain = Array(#""isSidechain":true"#.utf8)
    static let chunkBytes = 4 << 20

    public let agent: Agent
    public private(set) var end = 0
    public private(set) var repositories: [String: String] = [:]
    public private(set) var files: [String] = []
    private var seenFiles: Set<String> = []
    private var directories: [String: (identity: String, folder: String)?] = [:]

    public init(agent: Agent = .claude) {
        self.agent = agent
    }

    public mutating func read(_ url: URL) {
        guard let handle = try? FileHandle(forReadingFrom: url), let size = try? handle.seekToEnd() else { return }

        defer { try? handle.close() }
        if Int(size) < end { self = Self(agent: agent) }
        guard (try? handle.seek(toOffset: UInt64(end))) != nil else { return }

        var buffer = Data()
        while let chunk = try? handle.read(upToCount: Self.chunkBytes), !chunk.isEmpty {
            buffer.append(chunk)
            let consumed = apply(buffer)
            end += consumed
            buffer = Data(buffer.dropFirst(consumed))
        }
    }

    public var existingFiles: [String] {
        var seen: Set<String> = []
        return files.map { URL(filePath: $0).resolvingSymlinksInPath().path }.filter { FileManager.default.fileExists(atPath: $0) && seen.insert($0).inserted }
    }

    static func claudePaths(in line: UnsafeRawBufferPointer) -> [String] {
        let find = { (pattern: [UInt8]) in memmem(line.baseAddress, line.count, pattern, pattern.count) }
        guard find(toolUse) != nil, toolNames.contains(where: { find($0) != nil }), find(sidechain) == nil,
              let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
              let content = (object["message"] as? [String: Any])?["content"] as? [[String: Any]]
        else { return [] }

        return content.compactMap { item in
            guard item["type"] as? String == "tool_use", tools.contains(item["name"] as? String ?? ""), let input = item["input"] as? [String: Any] else { return nil }

            return input["file_path"] as? String ?? input["notebook_path"] as? String
        }
    }

    static func codexPaths(in line: UnsafeRawBufferPointer) -> [String] {
        let find = { (pattern: StaticString) in memmem(line.baseAddress, line.count, pattern.utf8Start, pattern.utf8CodeUnitCount) != nil }
        guard find("patch_apply_end") || find("FileChange"), let record = try? JSONDecoder().decode(CodexTranscript.Record.self, from: Data(line)), record.type == "event_msg" else { return [] }

        let payload = record.payload
        let isPatch = payload.type == "patch_apply_end"
        guard isPatch ? payload.success == true : payload.type == "item_completed" && payload.item?.type == "FileChange" && payload.item?.status == "completed",
              let changes = isPatch ? payload.changes : payload.item?.changes
        else { return [] }

        return changes.sorted { $0.key < $1.key }.flatMap { [$0.key] + ($0.value.movePath.map { [$0] } ?? []) }
    }

    static func antigravityPaths(in line: UnsafeRawBufferPointer) -> [String] {
        let find = { (pattern: StaticString) in memmem(line.baseAddress, line.count, pattern.utf8Start, pattern.utf8CodeUnitCount) != nil }
        guard find("PLANNER_RESPONSE"), find("write_file") || find("edit_file"), let step = try? JSONDecoder().decode(AntigravityTranscript.Step.self, from: Data(line)) else { return [] }

        return (step.toolCalls ?? []).compactMap { call in
            guard call.name == "write_file" || call.name == "edit_file" else { return nil }

            return call.args?.strings["Path"]
        }
    }

    mutating func apply(_ data: Data) -> Int {
        var paths: [String] = []
        let consumed = data.withUnsafeBytes { buffer -> Int in
            guard let base = buffer.baseAddress else { return 0 }

            var start = 0
            while start < buffer.count, let newline = memchr(base + start, 0x0A, buffer.count - start) {
                let line = UnsafeRawBufferPointer(rebasing: buffer[start..<base.distance(to: newline)])
                start = base.distance(to: newline) + 1
                paths += agent.harness.readEditedPaths(line)
            }
            return start
        }
        for path in paths where path.hasPrefix("/") {
            if seenFiles.insert(path).inserted { files.append(path) }

            let directory = (path as NSString).deletingLastPathComponent
            let found = directories[directory] ?? RepositoryRoot.worktree(containing: directory)
            directories[directory] = .some(found)
            guard let found else { continue }

            repositories[found.identity] = repositories[found.identity] ?? found.folder
        }
        return consumed
    }
}
