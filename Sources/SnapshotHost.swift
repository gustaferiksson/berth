#if DEBUG
import AppKit
import BerthCore
import Foundation
import GhosttyTerminal

extension Snapshot {
    static func captureHost(mode: String, store: Store, window: NSWindow, output: URL) async {
        if mode.hasPrefix("delegates-") { await captureHostedDelegates(mode: mode, store: store, window: window, output: output) }
        if mode == "reopen" { await captureHostReopen(store: store) }

        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil, let id = UserDefaults.standard.string(forKey: "snapshotHostID").flatMap(UUID.init) else {
            FileHandle.standardError.write(Data("snapshot: -snapshotHost needs CFFIXED_USER_HOME and -snapshotHostID <uuid>\n".utf8))
            exit(1)
        }

        let socket = store.hostSocket(of: id) ?? ""
        print("hosts directory \(Store.hostsDirectory), setting \(UserDefaults.standard.bool(forKey: GeneralSettings.keepsSessionsRunningKey))")
        func identity(_ label: String) -> Int32? {
            let found = SessionHost.probe(socketPath: socket)
            print("\(label): host \(found.map { "\($0.host) alive \(kill($0.host, 0) == 0)" } ?? "none"), child \(found.map { "\($0.child) alive \(kill($0.child, 0) == 0)" } ?? "none")")
            return found?.child
        }

        let parent: Tab.ID? = UserDefaults.standard.bool(forKey: "snapshotHostNested") ? UUID() : nil
        if let parent {
            store.openShell(cwd: NSHomeDirectory(), id: parent)
            store.tabs.replaceAll(store.tabs.map { $0.id == parent ? Tab(id: parent, kind: .claude, cwd: $0.cwd, sessionID: nil, terminal: $0.terminal) : $0 })
        }
        if mode == "new" {
            store.openShell(cwd: NSHomeDirectory(), command: "echo scrollback-marker; exec cat", id: id, parent: parent)
            print("tab hosted \(store.tabs.first { $0.id == id }?.isHosted ?? false), busy sessions \(store.busySessionCount), isIdle ignores terminal \(store.terminals.allSatisfy(\.isHosted))")
            for _ in 0..<100 where SessionHost.probe(socketPath: socket) == nil { try? await Task.sleep(for: .milliseconds(100)) }
            _ = identity("after open")
            try? await Task.sleep(for: .seconds(1))
            print("pasted \(store.tabs.first { $0.id == id }?.terminal.paste(text: "typed-by-run-1\r") ?? false)")
            try? await Task.sleep(for: .seconds(1))
        } else if mode == "reattach" {
            _ = identity("before reattach")
            let text = SessionHost.scrollback(socketPath: socket).map { String(decoding: $0, as: UTF8.self) } ?? ""
            print("scrollback replayed \(text.debugDescription), has marker \(text.contains("scrollback-marker")), has typed text \(text.contains("typed-by-run-1"))")
            store.reattach(id: id, kind: .shell, cwd: NSHomeDirectory(), sessionID: nil, parent: parent)
            print("tab hosted \(store.tabs.first { $0.id == id }?.isHosted ?? false)")
            try? await Task.sleep(for: .seconds(2))
            _ = identity("after reattach")
        } else if mode == "rekey" {
            guard let child = identity("before restore") else { exit(1) }

            let oldID = "00000000-0000-4000-8000-0000000000a1"
            let newID = "00000000-0000-4000-8000-0000000000b2"
            let sessions = URL(filePath: NSHomeDirectory()).appending(path: ".claude/sessions")
            try? FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
            let live = #"{"pid":\#(child),"sessionId":"\#(newID)","cwd":"\#(NSHomeDirectory())","kind":"interactive","status":"idle","startedAt":1000}"#
            try? Data(live.utf8).write(to: sessions.appending(path: "\(child).json"))
            let saved = #"[{"id":"\#(id.uuidString)","kind":"claude","cwd":"\#(NSHomeDirectory())","sessionID":"\#(oldID)","isSelected":true,"agent":"claude"}]"#
            UserDefaults.standard.setVolatileDomain(UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain).merging(["openTabs": Data(saved.utf8)]) { $1 }, forName: UserDefaults.argumentDomain)
            func report(_ label: String) {
                store.refreshLive()
                let shown = store.liveBySession[newID].map { !store.isRestoringTabs && store.isLockedElsewhere($0) && store.tab(forSession: newID) == nil }
                print("\(label): live \(shown != nil), shown locked \(shown ?? false), isLockedElsewhere \(store.isLockedElsewhere(store.liveBySession[newID])), tab for live session \(store.tab(forSession: newID) != nil), tab session \(store.tabs.first { $0.id == id }?.sessionID.map { $0 == newID ? "rekeyed" : $0 } ?? "no tab")")
            }
            store.isRestoringTabs = true
            report("between launch and restore")
            await store.probeSavedHosts()
            await store.restoreOpenTabs()
            store.isRestoringTabs = false
            report("after restore")
            try? await Task.sleep(for: .seconds(1))
            report("one second later")
            let passed = store.tab(forSession: newID) != nil && !store.isLockedElsewhere(store.liveBySession[newID])
            print("host rekey \(passed ? "PASS" : "FAIL")")
            try? FileManager.default.removeItem(at: sessions.appending(path: "\(child).json"))
            if !passed { exit(1) }
        } else if mode == "close" {
            store.reattach(id: id, kind: .shell, cwd: NSHomeDirectory(), sessionID: nil, parent: parent)
            try? await Task.sleep(for: .seconds(1))
            let child = identity("before close")
            store.close(id)
            try? await Task.sleep(for: .seconds(4))
            print("after close: host answers \(SessionHost.probe(socketPath: socket) != nil), child alive \(child.map { kill($0, 0) == 0 } ?? false), socket file \(FileManager.default.fileExists(atPath: socket))")
        }
        if parent != nil, let tab = store.tabs.first(where: { $0.id == id }) {
            store.activate(.tab(id))
            try? await Task.sleep(for: .seconds(1))
            let view = tab.terminal.attachedPlatformView
            print("nested \(tab.parentTabID != nil), pane \(store.sessionPane), in window \(view?.window != nil), frame \(view.map { "\(Int($0.frame.width))x\(Int($0.frame.height))" } ?? "none"), visible \(tab.terminal.isSurfaceVisible)")
        }
        guard let image = image(of: window), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { exit(1) }

        try? png.write(to: output)
        store.isTerminating = true
        ProcessAncestry.hangUpDescendants()
        exit(0)
    }
}
#endif
