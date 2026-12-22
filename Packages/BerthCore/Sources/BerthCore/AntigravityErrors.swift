import Foundation
import SQLite3

// agy writes an error that ends the turn (a 429 quota error, for one) only to the conversation database, never to the transcript
enum AntigravityErrors {
    struct Failure: Equatable {
        let index: Int
        let message: String
    }

    static let fallbackMessage = "Antigravity stopped with an error"
    private static let errorStepType: Int64 = 17

    static func database(forTranscript url: URL) -> URL? {
        let brain = url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let id = brain.lastPathComponent
        guard id.utf8.count == 36, UUID(uuidString: id) != nil else { return nil }

        return brain.deletingLastPathComponent().deletingLastPathComponent().appending(path: "conversations/\(id).db")
    }

    static func failures(in database: URL) -> [Failure] {
        rows(in: database, query: "SELECT idx, step_payload FROM steps WHERE step_type = \(errorStepType) ORDER BY idx")
    }

    static func turnEndingFailure(in database: URL) -> Failure? {
        rows(in: database, query: "SELECT idx, step_payload FROM steps WHERE idx = (SELECT MAX(idx) FROM steps) AND step_type = \(errorStepType)").first
    }

    private static func rows(in url: URL, query: String) -> [Failure] {
        let files = FileManager.default
        guard files.fileExists(atPath: url.path) else { return [] }

        // Without both sidecars agy has closed the database, and a plain read-only open would try to create them
        let isOpen = files.fileExists(atPath: url.path + "-wal") && files.fileExists(atPath: url.path + "-shm")
        var components = URLComponents()
        components.scheme = "file"
        components.path = url.path
        if !isOpen { components.queryItems = [URLQueryItem(name: "immutable", value: "1")] }
        guard let location = components.string else { return [] }

        var database: OpaquePointer?
        let opened = sqlite3_open_v2(location, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        defer { sqlite3_close(database) }
        guard opened == SQLITE_OK, let database else { return [] }

        sqlite3_busy_timeout(database, 25)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else { return [] }

        var failures: [Failure] = []
        while sqlite3_step(statement) == SQLITE_ROW, sqlite3_column_type(statement, 0) == SQLITE_INTEGER {
            let bytes = sqlite3_column_blob(statement, 1)
            let payload = bytes.map { Data(bytes: $0, count: Int(sqlite3_column_bytes(statement, 1))) } ?? Data()
            if let failure = failure(index: Int(sqlite3_column_int64(statement, 0)), payload: payload) { failures.append(failure) }
        }
        return failures
    }

    // The payload is protobuf: field 24 is the error, 24.4 set means agy retries it (and writes it to the transcript), 24.3.1 is the line agy prints, 24.3.2 the raw error
    static func failure(index: Int, payload: Data) -> Failure? {
        guard let error = Protobuf.fields(in: payload)[24]?.bytes else { return Failure(index: index, message: fallbackMessage) }

        let fields = Protobuf.fields(in: error)
        if fields[4]?.varint == 1 { return nil }

        let details = fields[3]?.bytes.map(Protobuf.fields) ?? [:]
        let message = [1, 2].lazy
            .compactMap { details[$0]?.bytes.flatMap { String(data: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        return Failure(index: index, message: message.map { String($0.prefix(TranscriptTail.maxText)) } ?? fallbackMessage)
    }
}

enum Protobuf {
    enum Field {
        case varint(UInt64)
        case bytes(Data)

        var varint: UInt64? {
            if case let .varint(value) = self { return value }
            return nil
        }

        var bytes: Data? {
            if case let .bytes(value) = self { return value }
            return nil
        }
    }

    // The first occurrence of each top-level field; parsing stops at the first malformed field
    static func fields(in data: Data) -> [Int: Field] {
        var reader = Reader(data: data)
        var fields: [Int: Field] = [:]
        while let key = reader.varint() {
            let number = Int(key >> 3)
            let wireType = key & 7
            let field: Field?
            if wireType == 0 {
                field = reader.varint().map(Field.varint)
            } else if wireType == 2 {
                field = reader.varint().flatMap { reader.bytes(count: $0) }.map(Field.bytes)
            } else if wireType == 1 || wireType == 5 {
                guard reader.bytes(count: wireType == 1 ? 8 : 4) != nil else { return fields }

                continue
            } else {
                return fields
            }
            guard let field else { return fields }

            if fields[number] == nil { fields[number] = field }
        }
        return fields
    }

    private struct Reader {
        let data: Data
        var offset: Int

        init(data: Data) {
            self.data = data
            offset = data.startIndex
        }

        mutating func varint() -> UInt64? {
            var value: UInt64 = 0
            var shift: UInt64 = 0
            while offset < data.endIndex, shift < 64 {
                let byte = data[offset]
                offset += 1
                value |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return value }

                shift += 7
            }
            return nil
        }

        mutating func bytes(count: UInt64) -> Data? {
            guard count <= UInt64(data.endIndex - offset) else { return nil }

            let end = offset + Int(count)
            defer { offset = end }
            return data[offset..<end]
        }
    }
}
