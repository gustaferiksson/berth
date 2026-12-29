import BerthCore
import CoreServices
import Foundation

final class FileWatcher {
    private let id = UUID().uuidString
    private let connection: MachineConnection?
    private var stream: FSEventStreamRef?
    private let onChange: ([String]) -> Void
    private(set) var isRunning = false

    init(paths: [String], latency: TimeInterval, onChange: @escaping ([String]) -> Void) {
        self.onChange = onChange
        let elsewhere = paths.first(where: MachinePath.isElsewhere)
        connection = elsewhere.flatMap { Store.shared.machines.connection(for: $0) }
        guard elsewhere == nil else {
            connection?.watch(paths, as: id, latency: latency, onChange: onChange)
            return
        }

        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info else { return }

            let watcher = Unmanaged<FileWatcher>.fromOpaque(info).takeUnretainedValue()
            let changed = (unsafeBitCast(paths, to: NSArray.self) as? [String]) ?? []
            MainActor.assumeIsolated { watcher.onChange(Array(changed.prefix(count))) }
        }
        stream = FSEventStreamCreate(
            nil, callback, &context, paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents)
        )
        guard let stream else { return }

        FSEventStreamSetDispatchQueue(stream, .main)
        isRunning = FSEventStreamStart(stream)
    }

    isolated deinit {
        connection?.unwatch(id)
        guard let stream else { return }

        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
