import Foundation

public protocol SessionIndex: Sendable {
    var root: URL { get }

    func url(ofSession id: String) -> URL?

    var searchSources: [TranscriptSearchIndex.Source] { get }
}

public struct TranscriptIndex: SessionIndex {
    struct Entry: Codable, Equatable, Sendable {
        let modified: Date
        let size: Int
        let summary: SessionSummary?
    }

    public let root: URL
    private let cacheURL: URL?
    private var entries: [String: Entry] = [:]
    private var marks: [String: Transcript.Mark] = [:]
    private var isLoaded = false
    private var isUnsaved = false
    private var savedAt = Date.distantPast

    public init(root: URL, cache: URL? = nil) {
        self.root = root
        cacheURL = cache
    }

    public mutating func refresh() -> [SessionSummary] {
        ScanStats.record(refreshes: 1)
        if !isLoaded, let cacheURL { entries = ScanCache.load(from: cacheURL) }
        isLoaded = true
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let projects = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        let files = projects.flatMap { project in
            ((try? FileManager.default.contentsOfDirectory(at: project, includingPropertiesForKeys: keys)) ?? [])
                .filter { $0.pathExtension == "jsonl" }
        }
        let previous = entries
        let candidates = files.compactMap { file -> (file: URL, modified: Date, size: Int)? in
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let modified = values.contentModificationDate, let size = values.fileSize
            else { return nil }

            return (file, modified, size)
        }
        let isCached = { (candidate: (file: URL, modified: Date, size: Int)) in
            previous[candidate.file.path].map { $0.modified == candidate.modified && $0.size == candidate.size } ?? false
        }
        let stale = candidates.filter { !isCached($0) }
        let parsed = ScanCache.parallelMap(stale) { [marks] candidate -> (entry: Entry, mark: Transcript.Mark?) in
            let cached = previous[candidate.file.path]
            if let summary = cached?.summary, let mark = marks[candidate.file.path],
               let grown = Transcript.summary(of: candidate.file, appendingTo: summary, after: mark, size: candidate.size, modified: candidate.modified) {
                return (Entry(modified: candidate.modified, size: candidate.size, summary: grown.summary), grown.mark)
            }

            let known = cached.flatMap { entry in entry.summary.map { (size: entry.size, lastPrompt: $0.lastPrompt, branches: $0.branches, pullRequests: $0.pullRequests, issueRefs: $0.issueRefs, context: $0.context) } }
            let summary = Transcript.summary(of: candidate.file, after: known, lastOutput: cached?.summary?.lastOutput, createdIssues: cached?.summary?.createdIssues ?? [], issueNumbers: cached?.summary?.issueNumbers ?? [], referencedPullRequests: cached?.summary?.referencedPullRequests ?? [])
            return (Entry(modified: candidate.modified, size: candidate.size, summary: summary ?? cached?.summary), summary == nil ? nil : Transcript.mark(of: candidate.file, size: candidate.size))
        }
        ScanStats.record(parsed: stale.count, hits: candidates.count - stale.count)
        let next = Dictionary(candidates.filter(isCached).compactMap { candidate in previous[candidate.file.path].map { (candidate.file.path, $0) } } + zip(stale, parsed).map { ($0.file.path, $1.entry) }) { $1 }
        marks = Dictionary(candidates.filter(isCached).compactMap { candidate in marks[candidate.file.path].map { (candidate.file.path, $0) } } + zip(stale, parsed).compactMap { candidate, parsed in parsed.mark.map { (candidate.file.path, $0) } }) { $1 }
        isUnsaved = isUnsaved || next != entries
        entries = next
        if let cacheURL, isUnsaved, Date.now.timeIntervalSince(savedAt) >= ScanCache.saveInterval {
            ScanCache.save(entries, to: cacheURL)
            isUnsaved = false
            savedAt = .now
        }
        return next.values.compactMap(\.summary)
    }

    public func url(ofSession id: String) -> URL? {
        entries.first { path, entry in
            entry.summary?.id == id || entry.summary == nil && path.hasSuffix("/\(id).jsonl")
        }.map { URL(filePath: $0.key) }
    }

    public var searchSources: [TranscriptSearchIndex.Source] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        return entries.flatMap { path, entry -> [TranscriptSearchIndex.Source] in
            guard let summary = entry.summary else { return [] }

            let url = URL(filePath: path)
            let subagents = (try? FileManager.default.contentsOfDirectory(at: url.deletingPathExtension().appending(path: "subagents"), includingPropertiesForKeys: Array(keys))) ?? []
            return [TranscriptSearchIndex.Source(sessionID: summary.id, url: url, modified: entry.modified, size: entry.size)]
                + subagents.compactMap { file in
                    guard file.pathExtension == "jsonl", let values = try? file.resourceValues(forKeys: keys), let modified = values.contentModificationDate, let size = values.fileSize else { return nil }

                    return TranscriptSearchIndex.Source(sessionID: summary.id, url: file, modified: modified, size: size)
                }
        }
    }
}
