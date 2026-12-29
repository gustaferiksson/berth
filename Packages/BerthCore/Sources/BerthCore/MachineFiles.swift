import Foundation

public struct FileKind: Codable, Sendable, Equatable {
    public let path: String
    public let isFolder: Bool
}

public struct SessionEdits: Codable, Sendable, Equatable {
    public let repositories: [String: String]
    public let files: [String]

    public init(repositories: [String: String], files: [String]) {
        self.repositories = repositories
        self.files = files
    }
}

public enum MachineFiles {
    /// Leaves out what doesn't exist. All paths are on the same Mac.
    public static func kinds(of paths: [String]) async throws -> [FileKind] {
        if let machine = paths.first.flatMap(MachinePath.split)?.machine {
            let found: [FileKind] = try await MachineLink.value(.kinds(paths: paths.map(MachinePath.unwrapped)), on: machine)
            return found.map { FileKind(path: MachinePath.wrapped($0.path, on: machine), isFolder: $0.isFolder) }
        }
        return await onBlockingThread {
            paths.compactMap { path in
                var isFolder: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) ? FileKind(path: path, isFolder: isFolder.boolValue) : nil
            }
        }
    }

    public static func list(_ folder: String) async throws -> [FileKind] {
        if let (machine, folder) = MachinePath.split(folder) { return try await MachineLink.value(.list(folder: folder), on: machine) }

        return try await onBlockingThread {
            try FileManager.default.contentsOfDirectory(atPath: folder).map { name in
                var isFolder: ObjCBool = false
                _ = FileManager.default.fileExists(atPath: folder + "/" + name, isDirectory: &isFolder)
                return FileKind(path: name, isFolder: isFolder.boolValue)
            }
        }
    }

    public static func trash(_ path: String) async throws -> String? {
        if let (machine, original) = MachinePath.split(path) {
            let trashed: String? = try await MachineLink.value(.trash(path: original), on: machine)
            return trashed.map { MachinePath.wrapped($0, on: machine) }
        }
        return try await onBlockingThread {
            var trashed: NSURL?
            try FileManager.default.trashItem(at: URL(filePath: path), resultingItemURL: &trashed)
            return trashed?.path
        }
    }

    public static func move(_ path: String, to destination: String) async throws {
        if let (machine, path) = MachinePath.split(path) {
            _ = try await MachineLink.data(.move(from: path, to: MachinePath.unwrapped(destination)), on: machine)
            return
        }
        try await onBlockingThread { try FileManager.default.moveItem(atPath: path, toPath: destination) }
    }

    public static func edits(ofSession sessionID: String, on machine: String) async throws -> SessionEdits {
        let edits: SessionEdits = try await MachineLink.value(.edits(sessionID: sessionID), on: machine)
        let place = { (path: String) in MachinePath.wrapped(path, on: machine) }
        RepositoryRoot.remember(Dictionary(edits.repositories.map { (place($0.value), (place($0.value), $0.key == $0.value ? nil : place($0.key))) }) { first, _ in first })
        return SessionEdits(repositories: Dictionary(edits.repositories.map { (place($0.key), place($0.value)) }) { first, _ in first }, files: edits.files.map(place))
    }
}
