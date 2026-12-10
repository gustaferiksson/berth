#if DEBUG
import AppKit
import BerthCore
import Foundation
import GhosttyTerminal
import UniformTypeIdentifiers

extension Snapshot {
    static func captureRemoteLive(folder: String, store: Store, window: NSWindow) async -> Never {
        guard UserDefaults.standard.bool(forKey: RemoteServer.enabledKey), UserDefaults.standard.string(forKey: RemoteServer.tokenKey) != nil, FileManager.default.fileExists(atPath: folder) else {
            fail("-snapshotRemoteLive needs an existing folder, -remoteEnabled YES, -remoteToken and -snapshotRemotePort")
        }

        store.remote.update()
        let names = (UserDefaults.standard.string(forKey: "snapshotRemoteLiveAgents") ?? "claude").split(separator: ",")
        var tabs: [(name: String, agent: Agent, id: Tab.ID)] = []
        for name in names {
            guard let agent = Agent(rawValue: String(name)), Store.isEnabled(agent), let tab = store.openSession(agent, cwd: folder, checkout: .main, selectsTab: false) else { fail("-snapshotRemoteLive could not start \(name)") }

            print("live \(name) tab \(tab)")
            tabs.append((String(name), agent, tab))
        }
        fflush(stdout)

        try? await Task.sleep(for: .seconds(8))
        for tab in tabs {
            if tab.agent == .claude { store.tabs.first { $0.id == tab.id }?.terminal.sendKey(TerminalKeyPress(.arrowDown)) }
            store.tabs.first { $0.id == tab.id }?.terminal.sendKey(.enter)
        }

        try? await Task.sleep(for: .seconds(6))
        for tab in tabs where tab.agent != .claude {
            store.tabs.first { $0.id == tab.id }?.terminal.paste(text: "Reply with the word ok")
            try? await Task.sleep(for: .milliseconds(500))
            store.tabs.first { $0.id == tab.id }?.terminal.sendKey(.enter)
        }

        let output = URL(filePath: UserDefaults.standard.string(forKey: "snapshotRemoteLiveShots") ?? NSTemporaryDirectory())
        while true {
            for tab in tabs {
                store.selectedTabID = tab.id
                try? await Task.sleep(for: .milliseconds(800))
                guard let image = image(of: window), let destination = CGImageDestinationCreateWithURL(output.appending(path: "terminal-\(tab.name).png") as CFURL, UTType.png.identifier as CFString, 1, nil) else { continue }

                CGImageDestinationAddImage(destination, image, nil)
                CGImageDestinationFinalize(destination)
            }
            try? await Task.sleep(for: .seconds(4))
        }
    }
}
#endif
