import Foundation
import Observation

enum PerfCounters {
    #if DEBUG
    private nonisolated(unsafe) static var bodies: [ObjectIdentifier: (name: String, count: Int)] = [:]
    private nonisolated(unsafe) static var notifications: [String: Int] = [:]
    private static var isObserving = false
    #endif

    @inline(__always)
    static func body(_ view: Any.Type) {
        #if DEBUG
        bodies[ObjectIdentifier(view), default: (String(describing: view), 0)].count += 1
        #endif
    }

    #if DEBUG
    static func observe(_ store: Store, properties: [(name: String, read: @MainActor @Sendable (Store) -> Void)]) {
        guard !isObserving else { return }

        isObserving = true
        for (name, read) in properties { track(name, store, read) }
    }

    private static func track(_ name: String, _ store: Store, _ read: @escaping @MainActor @Sendable (Store) -> Void) {
        withObservationTracking {
            read(store)
        } onChange: {
            notifications[name, default: 0] += 1
            Task { @MainActor in track(name, store, read) }
        }
    }
    #endif

    static func drain() -> (bodies: [String: Int], notifications: [String: Int]) {
        #if DEBUG
        defer {
            bodies = [:]
            notifications = [:]
        }
        return (Dictionary(bodies.values.map { ($0.name, $0.count) }) { $0 + $1 }, notifications)
        #else
        return ([:], [:])
        #endif
    }
}
