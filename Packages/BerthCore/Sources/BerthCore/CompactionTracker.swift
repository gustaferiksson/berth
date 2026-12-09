import Foundation

public struct CompactionTracker: Sendable {
    private static let commandMarker = Data("<command-name>/compact</command-name>".utf8)
    private static let replyMarker = Data(#""type":"assistant""#.utf8)
    private static let tailBytes = 16_384

    private var offsets: [String: UInt64] = [:]

    public init() {}

    public mutating func started(session: String, transcript: URL) {
        offsets[session] = Self.size(of: transcript)
    }

    /// Marks busy sessions that are compacting: from the PreCompact hook until the transcript gets its compact boundary or an assistant reply (a main-session compaction writes none, so a reply means the mark was a subagent's), or from a typed /compact command that has no boundary yet.
    public mutating func marking(_ live: [String: LiveSession], transcript: (String) -> URL?) -> [String: LiveSession] {
        offsets = offsets.filter { live[$0.key]?.status == "busy" }
        return live.mapValues { session in
            guard session.status == "busy", let url = transcript(session.sessionId) else { return session }

            if let offset = offsets[session.sessionId] {
                guard !Self.hasEnded(in: url, after: offset) else {
                    offsets[session.sessionId] = nil
                    return session
                }
            } else if Self.isTypedCompactRunning(in: url) {
                offsets[session.sessionId] = Self.size(of: url)
            } else {
                return session
            }

            var compacting = session
            compacting.isCompacting = true
            return compacting
        }
    }

    private static func size(of url: URL) -> UInt64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? 0
    }

    private static func hasEnded(in url: URL, after offset: UInt64) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url), (try? handle.seek(toOffset: offset)) != nil, let rest = try? handle.readToEnd() else { return false }

        return rest.range(of: TranscriptActivity.compactionMarker) != nil || rest.range(of: replyMarker) != nil
    }

    private static func isTypedCompactRunning(in url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url), let end = try? handle.seekToEnd(), (try? handle.seek(toOffset: end > UInt64(tailBytes) ? end - UInt64(tailBytes) : 0)) != nil, let tail = try? handle.readToEnd() else { return false }

        let lines = tail.split(separator: UInt8(ascii: "\n"))
        guard let command = lines.lastIndex(where: { $0.range(of: commandMarker) != nil }) else { return false }

        return !lines[command...].contains { $0.range(of: TranscriptActivity.compactionMarker) != nil || $0.range(of: replyMarker) != nil }
    }
}
