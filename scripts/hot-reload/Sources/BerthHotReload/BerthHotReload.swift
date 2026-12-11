import Foundation
@testable import InjectionLite

// InjectionLite's +load starts its own instance unless this class exists; install() starts a BerthInjection instead.
@objc(InjectionNext)
private final class SkipsDefaultBoot: NSObject {}

// InjectionLite 3.0.4 links on the run loop its file watcher uses, so a save during an injection re-enters inject(source:) and aborts on its lock.
// Saves that arrive mid-injection are queued and injected right after. Files older than this launch are skipped: the watcher replays them on the first save.
private final class BerthInjection: InjectionLite {
    private let launch = Date()
    private var isInjecting = false
    private var queued: [String] = []

    override func inject(source: String) {
        guard let modified = try? FileManager.default.attributesOfItem(atPath: source)[.modificationDate] as? Date, modified > launch else { return }
        guard !isInjecting else {
            if !queued.contains(source) { queued.append(source) }
            return
        }

        isInjecting = true
        super.inject(source: source)
        while !queued.isEmpty {
            super.inject(source: queued.removeFirst())
        }
        isInjecting = false
    }
}

private nonisolated(unsafe) var injection: InjectionLite?

@_cdecl("berth_hot_reload_install")
public func install() {
    injection = BerthInjection()
}
