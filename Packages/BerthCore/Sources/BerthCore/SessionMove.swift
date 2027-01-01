import Foundation

/// Takes a session to another Mac: its conversation under a new id, and the branch and uncommitted changes it works on.
public enum SessionMove {
    public static let feature = "sessionMoves"
    private static let chunkBytes = 4 << 20

    public struct Work: Codable, Sendable, Equatable {
        public let branch: String?
        public let upstream: String?
        public let subfolder: String
        public let state: String
    }

    public struct Departure: Codable, Sendable {
        public let agent: Agent
        public let sessionID: String
        public let newID: String
        public let transcript: String
        public let folder: String
        public let knownCommits: [String]?

        /// Without `knownCommits` only the conversation goes along.
        public init(agent: Agent, sessionID: String, newID: String, transcript: String, folder: String, knownCommits: [String]?) {
            self.agent = agent
            self.sessionID = sessionID
            self.newID = newID
            self.transcript = transcript
            self.folder = folder
            self.knownCommits = knownCommits
        }
    }

    public struct Package: Codable, Sendable {
        public let id: String
        public let size: Int
        public let work: Work?
    }

    public struct Arrival: Codable, Sendable {
        public let agent: Agent
        public let id: String
        public let file: String
        public let previousFolder: String
        public let folder: String
        public let work: Work?

        public init(agent: Agent, id: String, file: String, previousFolder: String, folder: String, work: Work?) {
            self.agent = agent
            self.id = id
            self.file = file
            self.previousFolder = previousFolder
            self.folder = folder
            self.work = work
        }
    }

    /// Where the session goes on, and whether its branch kept its name there.
    public struct Landing: Codable, Sendable {
        public let folder: String
        public let keepsBranch: Bool
    }

    public static func pack(_ departure: Departure, on machine: String?) async throws -> Package {
        if let machine { return try await MachineLink.value(.pack(departure), on: machine) }

        return try await pack(departure, home: FileManager.default.homeDirectoryForCurrentUser)
    }

    public static func unpack(_ arrival: Arrival, on machine: String?) async throws -> Landing {
        if let machine { return try await MachineLink.value(.unpack(arrival), on: machine) }

        return try await unpack(arrival, home: FileManager.default.homeDirectoryForCurrentUser)
    }

    public static func fetch(_ package: Package, from machine: String?, onProgress: @Sendable (Double) async -> Void) async throws -> URL {
        guard let machine else { return try archive(of: package.id) }

        let file = try archive(of: package.id).appendingPathExtension("part")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        var received = 0
        while received < package.size {
            try Task.checkCancellation()
            let chunk = try await MachineLink.data(.packed(id: package.id, offset: received), on: machine)
            guard !chunk.isEmpty else { throw ReviewGitError.elsewhere(message: "\(machine) stopped sending the session.") }

            try handle.write(contentsOf: chunk)
            received += chunk.count
            await onProgress(Double(received) / Double(package.size))
        }
        return file
    }

    static func chunk(of id: String, from offset: Int) throws -> Data {
        let file = try archive(of: id)
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let size = try Int(handle.seekToEnd())
        try handle.seek(toOffset: UInt64(max(offset, 0)))
        let chunk = try handle.read(upToCount: chunkBytes) ?? Data()
        if offset + chunk.count >= size { try FileManager.default.removeItem(at: file) }
        return chunk
    }

    static func pack(_ departure: Departure, home: URL) async throws -> Package {
        let file = try archive(of: departure.newID)
        let stage = file.deletingPathExtension()
        try? FileManager.default.removeItem(at: stage)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stage) }
        try await onBlockingThread { try SessionFiles(agent: departure.agent, home: home).pack(departure, into: stage) }
        let work = if let known = departure.knownCommits {
            try await MovedWork.pack(in: departure.folder, without: known, as: departure.newID, into: stage.appending(path: MovedWork.bundleName))
        } else {
            Work?.none
        }
        _ = try await ReviewGit.git(["-czf", file.path, "-C", stage.path, "."], in: stage.path, executable: "/usr/bin/tar", environment: ["COPYFILE_DISABLE": "1"])
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        return Package(id: departure.newID, size: size, work: work)
    }

    static func unpack(_ arrival: Arrival, home: URL) async throws -> Landing {
        let file = URL(filePath: arrival.file)
        let stage = try archive(of: arrival.id).deletingPathExtension().appendingPathExtension("in")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: stage)
            try? FileManager.default.removeItem(at: file)
        }
        _ = try await ReviewGit.git(["-xzf", file.path, "-C", stage.path], in: stage.path, executable: "/usr/bin/tar")
        let landing = if let work = arrival.work {
            try await MovedWork.place(work, from: stage.appending(path: MovedWork.bundleName), in: arrival.folder, as: arrival.id)
        } else {
            Landing(folder: arrival.folder, keepsBranch: true)
        }
        let canonical = try URL(filePath: landing.folder, directoryHint: .isDirectory).resourceValues(forKeys: [.canonicalPathKey]).canonicalPath ?? landing.folder
        try await onBlockingThread { try SessionFiles(agent: arrival.agent, home: home).install(arrival, from: stage, cwd: canonical) }
        return Landing(folder: canonical, keepsBranch: landing.keepsBranch)
    }

    private static func archive(of id: String) throws -> URL {
        guard UUID(uuidString: id) != nil else { throw ReviewGitError.elsewhere(message: "That is not a session id.") }

        return FileManager.default.temporaryDirectory.appending(path: "berth-moves/\(id).tgz")
    }
}
