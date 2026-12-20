#if DEBUG
import AppKit
import BerthCore
import Foundation
import GhosttyTerminal

extension Snapshot {
    static func markStaleSessions(store: Store, window: NSWindow, output: URL) async {
        guard let stale = UserDefaults.standard.string(forKey: "snapshotStaleSessions") else { return }

        store.staleTabIDs = Set(store.tabs.map(\.id))
        if stale == "confirm" {
            await store.reopenSelected()
            try? await Task.sleep(for: .seconds(2))
            if let frameView = window.attachedSheet?.contentView?.superview, let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) {
                frameView.cacheDisplay(in: frameView.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output.path + ".confirm.png"))
            }
        }
        print("stale tabs \(store.staleTabs.count), build \(Store.build ?? "-"), reopen all available \(AppAction.reopenStaleSessions.isAvailable(in: store)), confirm \(store.confirmingReopen.map { "\($0.name ?? "-") stopping \($0.stopping)" } ?? "none")")
    }

    static func captureHostReopen(store: Store) async -> Never {
        let passed = await probeHostReopen(store: store)
        print("host reopen \(passed ? "PASS" : "FAIL")")
        for tab in store.tabs { store.close(tab.id) }
        try? await Task.sleep(for: .seconds(4))
        exit(passed ? 0 : 1)
    }

    private static func probeHostReopen(store: Store) async -> Bool {
        let home = NSHomeDirectory()
        let sessionID = "00000000-0000-4000-8000-0000000000c3"
        let current = UUID()
        let shell = UUID()
        store.openShell(cwd: home, id: current)
        store.openShell(cwd: home, command: "/bin/sh -c '/bin/sleep 600 & wait'", id: shell)
        launchCommandOverride = "/bin/cat"
        let session = store.openSession(.claude, cwd: home, resuming: sessionID)
        launchCommandOverride = nil
        guard let session else { return false }

        let stale = [shell, session]
        let sockets = stale.compactMap { store.hostSocket(of: $0) }
        let allSockets = ([current] + stale).compactMap { store.hostSocket(of: $0) }
        for _ in 0..<100 where allSockets.contains(where: { SessionHost.probe(socketPath: $0) == nil }) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let before = sockets.map { SessionHost.probe(socketPath: $0)?.child }
        print("hosted \(store.tabs.map(\.isHosted)), records \(allSockets.map { SessionHost.build(socketPath: $0) == Store.build ? "this build" : "other" })")
        for socket in sockets { FileManager.default.createFile(atPath: socket + ".build", contents: Data("older-build".utf8)) }

        let saved = store.tabs.map { #"{"id":"\#($0.id.uuidString)","kind":"\#($0.kind.rawValue)","cwd":"\#(home)"}"# }
        UserDefaults.standard.setVolatileDomain(UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain).merging(["openTabs": Data("[\(saved.joined(separator: ","))]".utf8)]) { $1 }, forName: UserDefaults.argumentDomain)
        await store.probeSavedHosts()
        let marked = stale.allSatisfy(store.staleTabIDs.contains) && !store.staleTabIDs.contains(current)
        print("stale after probe \(marked ? "only the older build's tabs" : "wrong \(store.staleTabIDs.count)"), reopen all available \(AppAction.reopenStaleSessions.isAvailable(in: store))")

        let order = store.tabs.map(\.id)
        store.activate(.tab(shell))
        await store.reopenSelected()
        let stopping = store.confirmingReopen?.stopping ?? []
        print("shell confirm stopping \(stopping)")
        store.confirmReopen()
        for _ in 0..<50 where store.staleTabIDs.contains(shell) {
            try? await Task.sleep(for: .milliseconds(100))
        }

        store.fakeLiveSessions = [LiveSession(pid: 0, sessionId: sessionID, cwd: home, status: "busy")]
        store.refreshLive()
        await store.reopenAllStale()
        try? await Task.sleep(for: .seconds(2))
        let waited = store.confirmingReopen == nil && SessionHost.probe(socketPath: sockets[1])?.child == before[1]
        print("mid-turn session waits for its turn \(waited), confirm \(store.confirmingReopen?.stopping ?? []), deferred \(store.reopensAfterTurn.contains(session))")
        store.fakeLiveSessions = [LiveSession(pid: 0, sessionId: sessionID, cwd: home, status: "idle")]
        store.refreshLive()
        for _ in 0..<100 where sockets.contains(where: { SessionHost.probe(socketPath: $0) == nil }) || store.tabs.first(where: { $0.id == shell })?.terminal.configuration.command?.contains("sleep") == true {
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .seconds(1))

        let after = sockets.map { SessionHost.probe(socketPath: $0)?.child }
        let restarted = zip(before, after).allSatisfy { old, new in old != nil && new != nil && old != new && kill(old ?? 0, 0) != 0 }
        let records = sockets.allSatisfy { SessionHost.build(socketPath: $0) == Store.build }
        let tab = store.tabs.first { $0.id == session }
        let kept = store.tabs.map(\.id) == order && tab?.kind == .claude && tab?.sessionID == sessionID && store.tabs.allSatisfy(\.isHosted)
        print("restarted \(restarted) (\(before) -> \(after)), records this build \(records), order and session kept \(kept), stale left \(store.staleTabs.count), shell command \(store.tabs.first { $0.id == shell }?.terminal.configuration.command ?? "-")")
        return marked && !stopping.isEmpty && waited && restarted && records && kept && store.staleTabs.isEmpty
    }
}
#endif
