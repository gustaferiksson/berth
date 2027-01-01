import Foundation
import SQLite3

/// The files each agent keeps of one conversation.
struct SessionFiles {
    private static let transcriptName = "session.jsonl"
    private static let linesName = "lines.jsonl"
    private static let folderName = "files"
    private static let databaseName = "conversation.db"
    private static let annotationName = "annotation.pbtxt"

    let agent: Agent
    let home: URL

    private var root: URL {
        switch agent {
        case .claude: home.appending(path: ".claude")
        case .codex: CodexIndex.home(environment: ProcessInfo.processInfo.environment, user: home)
        case .antigravity: AntigravityIndex.home(user: home)
        }
    }

    func pack(_ departure: SessionMove.Departure, into stage: URL) throws {
        let files = FileManager.default
        let transcript = URL(filePath: departure.transcript)
        let id = departure.sessionID
        switch agent {
        case .claude:
            try files.copyItem(at: transcript, to: stage.appending(path: Self.transcriptName))
            try copyIfPresent(transcript.deletingPathExtension(), to: stage.appending(path: Self.folderName))

        case .codex:
            try files.copyItem(at: transcript, to: stage.appending(path: transcript.lastPathComponent.replacing(id, with: departure.newID)))
            try lines(of: root.appending(path: "session_index.jsonl"), about: id).write(to: stage.appending(path: Self.linesName))

        case .antigravity:
            try copyDatabase(root.appending(path: "conversations/\(id).db"), to: stage.appending(path: Self.databaseName))
            try copyIfPresent(root.appending(path: "brain/\(id)"), to: stage.appending(path: Self.folderName))
            try copyIfPresent(root.appending(path: "annotations/\(id).pbtxt"), to: stage.appending(path: Self.annotationName))
            try lines(of: root.appending(path: "history.jsonl"), about: id).write(to: stage.appending(path: Self.linesName))
        }

        let copies = files.enumerator(at: stage, includingPropertiesForKeys: [.isRegularFileKey])?.compactMap { $0 as? URL } ?? []
        for file in copies where try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
            try replace(Data(id.utf8), with: Data(departure.newID.utf8), in: file)
        }
    }

    func install(_ arrival: SessionMove.Arrival, from stage: URL, cwd: String) throws {
        let files = FileManager.default
        let id = arrival.id
        switch agent {
        case .claude:
            let slug = String(cwd.utf16.map { unit in UInt8(exactly: unit).map(UnicodeScalar.init).flatMap { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? Character($0) : nil } ?? "-" })
            guard slug.count <= 200 else { throw ReviewGitError.elsewhere(message: "The path \(cwd) is too long for Claude to find the session in.") }

            let project = root.appending(path: "projects/\(slug)")
            let transcript = stage.appending(path: Self.transcriptName)
            try append(json(["type": "relocated", "sessionId": id, "relocatedCwd": cwd]), to: transcript)
            try move(transcript, to: project.appending(path: "\(id).jsonl"))
            try moveIfPresent(stage.appending(path: Self.folderName), to: project.appending(path: id))

        case .codex:
            guard let name = try files.contentsOfDirectory(atPath: stage.path).first(where: { $0.hasPrefix("rollout-") }), let day = name.firstMatch(of: /^rollout-(\d{4})-(\d{2})-(\d{2})T/) else { throw ReviewGitError.elsewhere(message: "The Codex session arrived without its transcript.") }

            let rollout = stage.appending(path: name)
            try replace(Data("\"cwd\":".utf8) + json(arrival.previousFolder), with: Data("\"cwd\":".utf8) + json(cwd), in: rollout)
            try move(rollout, to: root.appending(path: "sessions/\(day.1)/\(day.2)/\(day.3)/\(name)"))
            try append(Data(contentsOf: stage.appending(path: Self.linesName)), to: root.appending(path: "session_index.jsonl"))

        case .antigravity:
            try move(stage.appending(path: Self.databaseName), to: root.appending(path: "conversations/\(id).db"))
            try moveIfPresent(stage.appending(path: Self.folderName), to: root.appending(path: "brain/\(id)"))
            try moveIfPresent(stage.appending(path: Self.annotationName), to: root.appending(path: "annotations/\(id).pbtxt"))
            let recorded = try Data(contentsOf: stage.appending(path: Self.linesName)).split(separator: 10).map { line in
                try (JSONSerialization.jsonObject(with: line) as? [String: Any] ?? [:]).merging(["workspace": cwd]) { $1 }
            }
            // agy lists a conversation only once its history has a line of it
            let history = recorded.isEmpty ? [["display": "", "timestamp": Int(Date.now.timeIntervalSince1970 * 1000), "workspace": cwd, "conversationId": id]] : recorded
            try append(Data(history.map(json).joined(separator: [10])), to: root.appending(path: "history.jsonl"))
        }
    }

    private func json(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes, .fragmentsAllowed])
    }

    private func lines(of file: URL, about id: String) throws -> Data {
        guard FileManager.default.fileExists(atPath: file.path) else { return Data() }

        return try Data(Data(contentsOf: file, options: .mappedIfSafe).split(separator: 10).filter { $0.range(of: Data(id.utf8)) != nil }.joined(separator: [10]))
    }

    private func append(_ lines: Data, to file: URL) throws {
        guard !lines.isEmpty else { return }

        if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
        let handle = try FileHandle(forUpdating: file)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        if size > 0 { try handle.seek(toOffset: size - 1) }
        let endsLine = try size == 0 || handle.read(upToCount: 1) == Data([10])
        try handle.write(contentsOf: (endsLine ? Data() : Data([10])) + lines + [10])
    }

    private func replace(_ old: Data, with new: Data, in file: URL) throws {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard var found = data.range(of: old) else { return }

        var replaced = Data(capacity: data.count)
        var start = data.startIndex
        while true {
            replaced += data[start..<found.lowerBound] + new
            start = found.upperBound
            guard let next = data.range(of: old, in: start..<data.endIndex) else { break }

            found = next
        }
        try (replaced + data[start...]).write(to: file, options: .atomic)
    }

    private func move(_ file: URL, to destination: URL) throws {
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.moveItem(at: file, to: destination)
    }

    private func moveIfPresent(_ file: URL, to destination: URL) throws {
        if FileManager.default.fileExists(atPath: file.path) { try move(file, to: destination) }
    }

    private func copyIfPresent(_ file: URL, to destination: URL) throws {
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.copyItem(at: file, to: destination) }
    }

    // While agy has it open, the latest steps are only in the write-ahead log, which a plain copy leaves out
    private func copyDatabase(_ file: URL, to destination: URL) throws {
        guard FileManager.default.fileExists(atPath: file.path + "-wal") else { return try FileManager.default.copyItem(at: file, to: destination) }

        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_busy_timeout(database, 5000) == SQLITE_OK,
              sqlite3_exec(database, "VACUUM INTO '\(destination.path.replacing("'", with: "''"))'", nil, nil, nil) == SQLITE_OK
        else { throw ReviewGitError.elsewhere(message: "Antigravity’s conversation couldn’t be read.") }
    }
}
