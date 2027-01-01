import Foundation
import os

public enum MachineCall: Codable, Sendable {
    public static let feature = "calls"
    public static let chunkBytes = 512 << 10
    public static let maxBytes = 16 << 20

    case git(arguments: [String], folder: String, input: Data?, timeout: TimeInterval?)
    case text(path: String, root: String?)
    case save(text: String, path: String, root: String, base: String)
    case image(path: String, root: String)
    case lineCounts(paths: [String], root: String)
    case isInRepository(folder: String)
    case kinds(paths: [String])
    case list(folder: String)
    case trash(path: String)
    case move(from: String, to: String)
    case edits(sessionID: String)
    case pack(SessionMove.Departure)
    case packed(id: String, offset: Int)
    case unpack(SessionMove.Arrival)

    private var paths: [String] {
        switch self {
        case let .git(_, folder, _, _), let .isInRepository(folder), let .list(folder): [folder]
        case let .text(path, root): [root ?? path]
        case let .save(_, _, root, _), let .image(_, root): [root]
        case let .lineCounts(paths, root): [root] + paths.map { root + "/" + $0 }
        case let .kinds(paths): paths
        case let .trash(path): [path]
        case let .move(from, to): [from, to]
        case let .pack(departure): [departure.folder, departure.transcript]
        case let .unpack(arrival): [arrival.folder, arrival.file]
        case .edits, .packed: []
        }
    }

    public static func isLocal(_ path: String) -> Bool {
        path.hasPrefix("/") && !MachinePath.isElsewhere(path) && !path.contains("\0") && !path.split(separator: "/").contains("..")
    }

    public func run(edits: @Sendable (_ sessionID: String) async throws -> SessionEdits) async throws -> Data {
        guard paths.allSatisfy(Self.isLocal) else { throw ReviewGitError.elsewhere(message: "That path isn’t on this Mac.") }

        let encoder = JSONEncoder()
        switch self {
        case let .git(arguments, folder, input, timeout): return try await ReviewGit.git(arguments, in: folder, timeout: timeout.map { min(max($0, 1), 600) }, input: input)

        case let .text(path, root?): return try await encoder.encode(ReviewGit.text(of: path, in: root))

        case let .text(path, nil): return try await encoder.encode(ReviewGit.text(at: path))

        case let .image(path, root): return try await ReviewGit.imageFile(path, in: root) ?? Data()

        case let .lineCounts(paths, root): return try await encoder.encode(ReviewGit.lineCounts(of: paths, in: root))

        case let .isInRepository(folder): return try await encoder.encode(ReviewGit.isInRepository(folder))

        case let .kinds(paths): return try await encoder.encode(MachineFiles.kinds(of: paths))

        case let .list(folder): return try await encoder.encode(MachineFiles.list(folder))

        case let .trash(path): return try await encoder.encode(MachineFiles.trash(path))

        case let .edits(sessionID): return try await encoder.encode(edits(sessionID))

        case let .pack(departure): return try await encoder.encode(SessionMove.pack(departure, on: nil))

        case let .packed(id, offset): return try await onBlockingThread { try SessionMove.chunk(of: id, from: offset) }

        case let .unpack(arrival): return try await encoder.encode(SessionMove.unpack(arrival, on: nil))

        case let .save(text, path, root, base):
            try await ReviewGit.save(text, to: path, in: root, replacing: base)
            return Data()

        case let .move(from, to):
            try await MachineFiles.move(from, to: to)
            return Data()
        }
    }
}

public enum MachineLink {
    public typealias Perform = @Sendable (_ call: MachineCall, _ machine: String) async throws -> Data

    private static let current = OSAllocatedUnfairLock<Perform?>(initialState: nil)

    public static func connect(_ perform: @escaping Perform) {
        current.withLock { $0 = perform }
    }

    static func data(_ call: MachineCall, on machine: String) async throws -> Data {
        guard let perform = current.withLock(\.self) else { throw ReviewGitError.elsewhere(message: "\(machine) is not connected.") }

        return try await perform(call, machine)
    }

    static func value<Value: Decodable>(_ call: MachineCall, on machine: String) async throws -> Value {
        try await JSONDecoder().decode(Value.self, from: data(call, on: machine))
    }
}
