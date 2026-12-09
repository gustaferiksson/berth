import Foundation

extension Snapshot {
    #if DEBUG
    static let timesLaunch = UserDefaults.standard.bool(forKey: "snapshotLaunchTiming")
    static let cachesScans = timesLaunch && usesTemporaryHome
    #else
    static let timesLaunch = false
    static let cachesScans = false
    #endif
}

#if DEBUG
import BerthCore
import Darwin

extension Snapshot {
    static let usesTemporaryHome: Bool = {
        guard let account = getpwuid(getuid()),
              let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], home.hasPrefix("/")
        else { return false }

        return URL(filePath: home).resolvingSymlinksInPath().standardizedFileURL.path != URL(filePath: String(cString: account.pointee.pw_dir)).resolvingSymlinksInPath().standardizedFileURL.path
    }()

    static func captureLaunchTiming(store: Store) async -> Never {
        func fail(_ reason: String) -> Never {
            print("launch timing FAIL \(reason)")
            exit(1)
        }

        guard usesTemporaryHome, let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], !store.persistsTabs
        else { fail("-snapshotLaunchTiming needs a temporary CFFIXED_USER_HOME and persistence off") }

        let deadline = ContinuousClock.now + .seconds(600)
        while !store.hasScanned, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        guard store.hasScanned else { fail("the scan never finished") }

        try? await Task.sleep(for: .seconds(3))
        let counts = ScanStats.counts
        let agents = Dictionary(grouping: store.summaries, by: \.agent).mapValues(\.count)
        let format = { (value: Double?) in value.map { String(format: "%.0f", $0) } ?? "never" }
        print("launch timing resolve \(format(LaunchTiming.milliseconds(ofSpan: "resolve"))) ms, home \(home) caches \(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.path ?? "none")")
        print("launch timing first sessions \(format(LaunchTiming.milliseconds(ofMark: "firstSessions"))) ms, scan done \(format(LaunchTiming.milliseconds(ofMark: "scanDone"))) ms, after app init \(format(LaunchTiming.milliseconds(ofMark: "appInit"))) ms")
        print("launch timing sessions \(store.summaries.count) (claude \(agents[.claude] ?? 0), codex \(agents[.codex] ?? 0), antigravity \(agents[.antigravity] ?? 0)), Store.refresh calls \(LaunchTiming.count(of: "refresh")), index refreshes \(counts.refreshes)")
        print("launch timing index time claude \(format(LaunchTiming.milliseconds(ofSpan: "claude"))) ms, codex \(format(LaunchTiming.milliseconds(ofSpan: "codex"))) ms, antigravity \(format(LaunchTiming.milliseconds(ofSpan: "antigravity"))) ms (summed over every refresh)")
        print("launch timing files parsed \(counts.parsed), cache hits \(counts.hits), read \(counts.bytesRead / 1_000_000) MB")
        exit(0)
    }
}
#endif
