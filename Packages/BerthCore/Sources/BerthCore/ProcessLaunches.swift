import os

public enum ProcessLaunches {
    private static let counts = OSAllocatedUnfairLock(initialState: [String: Int]())

    public static var all: [String: Int] { counts.withLock { $0 } }

    public static func record(_ tool: String, _ arguments: [String]) {
        let command = arguments.first { !$0.hasPrefix("-") } ?? ""
        counts.withLock { $0["\(tool) \(command)", default: 0] += 1 }
    }
}
