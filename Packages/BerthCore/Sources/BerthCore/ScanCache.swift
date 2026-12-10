import Foundation
import os

enum ScanCache {
    static let schema = 3
    static let saveInterval: TimeInterval = 30

    private struct Stored<Value: Codable>: Codable {
        let schema: Int
        let entries: [String: Value]
    }

    static func load<Value: Codable>(from url: URL, schema expected: Int = schema) -> [String: Value] {
        guard let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode(Stored<Value>.self, from: data),
              stored.schema == expected
        else { return [:] }

        return stored.entries
    }

    static func parallelMap<Input: Sendable, Output: Sendable>(_ inputs: [Input], _ transform: @Sendable (Input) -> Output) -> [Output] {
        let results = OSAllocatedUnfairLock(initialState: [Output?](repeating: nil, count: inputs.count))
        DispatchQueue.concurrentPerform(iterations: inputs.count) { position in
            let output = transform(inputs[position])
            results.withLock { $0[position] = output }
        }
        return results.withLock { $0.compactMap(\.self) }
    }

    static func save(_ entries: [String: some Codable], to url: URL, schema: Int = schema) {
        guard let data = try? JSONEncoder().encode(Stored(schema: schema, entries: entries)) else { return }

        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
