import Foundation

public protocol SessionIndex: Sendable {
    var root: URL { get }

    func url(ofSession id: String) -> URL?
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
        let next = files.reduce(into: [String: Entry]()) { result, file in
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let modified = values.contentModificationDate, let size = values.fileSize
            else { return }

            if let cached = entries[file.path], cached.modified == modified, cached.size == size {
                result[file.path] = cached
                ScanStats.record(hits: 1)
                return
            }
            ScanStats.record(parsed: 1)
            let known = entries[file.path].flatMap { entry in entry.summary.map { (size: entry.size, lastPrompt: $0.lastPrompt, branches: $0.branches, pullRequests: $0.pullRequests, issueRefs: $0.issueRefs, context: $0.context) } }
            result[file.path] = Entry(modified: modified, size: size, summary: Transcript.summary(of: file, after: known, createdIssues: entries[file.path]?.summary?.createdIssues ?? []) ?? entries[file.path]?.summary)
        }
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
