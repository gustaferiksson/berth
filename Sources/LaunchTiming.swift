import BerthUI
import Foundation
import os

nonisolated enum LaunchTiming {
    private struct State {
        var marks: [String: Duration] = [:]
        var spans: [String: Duration] = [:]
        var counts: [String: Int] = [:]
    }

    static let start = ContinuousClock.now
    static let signposter = OSSignposter(subsystem: Bundle.main.bundleIdentifier ?? "dev.gustaf.berth", category: "launch")
    private static let state = OSAllocatedUnfairLock(initialState: State())

    static func mark(_ name: String) {
        let elapsed = ContinuousClock.now - start
        state.withLock { if $0.marks[name] == nil { $0.marks[name] = elapsed } }
        signposter.emitEvent("mark", "\(name)")
    }

    static func count(_ name: String) {
        state.withLock { $0.counts[name, default: 0] += 1 }
    }

    static func measure<Result>(_ name: String, _ body: () -> Result) -> Result {
        let interval = signposter.beginInterval("index", id: signposter.makeSignpostID(), "\(name)")
        let began = ContinuousClock.now
        defer {
            let elapsed = ContinuousClock.now - began
            state.withLock { $0.spans[name, default: .zero] += elapsed }
            signposter.endInterval("index", interval)
        }
        return body()
    }

    static func milliseconds(ofMark name: String) -> Double? {
        state.withLock { $0.marks[name] }.map(milliseconds)
    }

    static func milliseconds(ofSpan name: String) -> Double {
        milliseconds(state.withLock { $0.spans[name] ?? .zero })
    }

    static func count(of name: String) -> Int {
        state.withLock { $0.counts[name] ?? 0 }
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }
}
