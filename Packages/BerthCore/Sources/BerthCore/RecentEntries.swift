import Foundation

public struct RecentEntries: Sendable {
    static let maxEntries = 2000

    public let url: URL
    public private(set) var entries: [RemoteEntry] = []
    private var end: Int?
    private var queue: [String] = []

    public init(url: URL) {
        self.url = url
    }

    // Trims to where a fresh tail read stops (readWindow's entry and prompt minimums), which always holds a trailing wait streak whole
    public mutating func read(using harness: Harness = .claude) {
        guard let chunk = harness.readLiveTranscript(url, end, queue) else {
            self = Self(url: url)
            return
        }

        let combined = chunk.isContinuation ? entries + chunk.entries : chunk.entries
        var start = combined.endIndex
        var prompts = 0
        while start > combined.startIndex, prompts < TranscriptTail.minPrompts || combined.count - start < TranscriptTail.minEntries {
            start -= 1
            if combined[start].kind == .prompt { prompts += 1 }
        }
        entries = Array(combined[max(start, combined.count - Self.maxEntries)...])
        end = chunk.end
        queue = chunk.queue
    }
}
