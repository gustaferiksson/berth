#if DEBUG
import AppKit
import GhosttyTerminal

extension Snapshot {
    static func probeTerminalResize(store: Store, window: NSWindow, output: URL) async {
        let hostedID = UUID()
        if UserDefaults.standard.string(forKey: "snapshotTerminalResize") == "hosted" { store.openShell(cwd: UserDefaults.standard.string(forKey: "snapshotTerminalResizeFolder") ?? NSHomeDirectory(), id: hostedID) }
        guard let shell = UserDefaults.standard.string(forKey: "snapshotTerminalResize") == "hosted" ? store.tabs.first(where: { $0.id == hostedID }) : store.terminals.first else { return }

        print("terminal resize: hosted \(shell.isHosted)")
        store.activate(.tab(shell.id))
        try? await Task.sleep(for: .seconds(3))
        _ = shell.terminal.paste(text: "seq 1 40; (( ${+precmd_functions[(r)_ghostty_precmd]} )) && print INTEGRA\"\"TED")
        _ = shell.terminal.sendKey(.enter)
        try? await Task.sleep(for: .seconds(2))
        AppAction.findInTerminal.perform(on: store)
        store.terminalSearch?.needle = "INTEGRATED"
        try? await Task.sleep(for: .seconds(1))
        let total = store.terminalSearch?.total ?? -1
        let start = window.contentView?.frame.size ?? .zero
        var minWidth = CGFloat.infinity
        let widths = Array(stride(from: start.width, to: 300, by: -10)) + Array(stride(from: 300, to: start.width, by: 10))
        for width in widths {
            window.setContentSize(NSSize(width: width, height: start.height))
            try? await Task.sleep(for: .milliseconds(10))
            if let surface = shell.terminal.attachedPlatformView?.frame.width, surface > 0 { minWidth = min(minWidth, surface) }
        }
        try? await Task.sleep(for: .seconds(2))
        print("terminal resize: \(widths.count) widths, surface min width \(Int(minWidth)), integrated marks \(total) \(total == 1 ? "PASS" : "FAIL")")
        if let image = image(of: window) { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output.path + ".resize.png")) }
        if shell.isHosted { store.close(shell.id) }
        try? await Task.sleep(for: .seconds(2))
        ProcessAncestry.hangUpDescendants()
        exit(total == 1 ? 0 : 1)
    }
}
#endif
