#if DEBUG
import AppKit
import BerthCore
import Foundation

extension Snapshot {
    static func captureReviewLanguageServerRestart(store: Store, output: URL, window: NSWindow, model: ReviewModel, descendants: @escaping (NSView) -> [NSView], save: (String) -> Void, report: (String) -> Void) async {
        await captureReviewLanguageServers(to: output, window: window, model: model, descendants: descendants, save: save, report: report)
        guard let state = UserDefaults.standard.string(forKey: "snapshotReviewRestartServers") else { return }

        let shown = { descendants(window.contentView ?? NSView()).compactMap { $0 as? ReviewTextView }.last?.diagnostics.map(\.message) ?? [] }
        let pid = { (try? String(contentsOfFile: "\(state)/pid", encoding: .utf8)).flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) } }
        let before = (pid: pid(), diagnostics: shown())

        store.paletteContext = .review
        store.launcherMode = .palette
        try? await Task.sleep(for: .seconds(1))
        save(".palette.png")
        let restartActions = [AppAction.restartLanguageServers] + (model.language?.runningServers ?? []).map(AppAction.restartLanguageServer)
        print("restart palette: \(restartActions.filter { $0.isAvailable(in: store) }.map(\.title)), subtitle \(model.language?.runningServers ?? [])")
        store.launcherMode = nil

        try? FileManager.default.removeItem(atPath: "\(state)/marker")
        AppAction.restartLanguageServers.perform(on: store)
        let clock = ContinuousClock.now
        while ContinuousClock.now - clock < .seconds(30), pid() == before.pid { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(2))
        let after = (pid: pid(), diagnostics: shown())

        let isOldGone = before.pid.map { kill($0, 0) != 0 } == true
        let isNewAlive = after.pid.map { $0 != before.pid && kill($0, 0) == 0 } == true
        let passed = !before.diagnostics.isEmpty && isOldGone && isNewAlive && after.diagnostics.isEmpty
        print("restart servers: \(passed ? "PASS" : "FAIL") pid \(before.pid.map(String.init) ?? "-") → \(after.pid.map(String.init) ?? "-"), old gone \(isOldGone), new alive \(isNewAlive), diagnostics \(before.diagnostics) → \(after.diagnostics)")
        save(".restarted.png")
        if !passed { exit(1) }
    }
}
#endif
