import os

public enum ScanStats {
    public struct Counts: Sendable, Equatable {
        public var refreshes = 0
        public var parsed = 0
        public var hits = 0
        public var bytesRead = 0
    }

    private static let state = OSAllocatedUnfairLock(initialState: Counts())

    public static var counts: Counts { state.withLock { $0 } }

    static func record(refreshes: Int = 0, parsed: Int = 0, hits: Int = 0, bytesRead: Int = 0) {
        state.withLock { counts in
            counts.refreshes += refreshes
            counts.parsed += parsed
            counts.hits += hits
            counts.bytesRead += bytesRead
        }
    }
}
