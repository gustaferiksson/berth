import Foundation

actor WorktreeListCache {
    static let shared = WorktreeListCache()

    private var lists: [String: (fingerprint: String, entries: [WorktreeEntry])] = [:]

    func entries(in root: String, fingerprint: String) -> [WorktreeEntry]? {
        guard let cached = lists[root], cached.fingerprint == fingerprint, cached.entries.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return nil }

        return cached.entries
    }

    func store(_ entries: [WorktreeEntry], in root: String, fingerprint: String) {
        lists[root] = (fingerprint, entries)
    }

    nonisolated static func fingerprint(of root: String) -> String? {
        let dotGit = URL(filePath: root).appending(path: ".git")
        guard (try? dotGit.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return nil }

        func stamp(_ url: URL) -> String {
            ((try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate).map { String($0.timeIntervalSince1970) } ?? "-"
        }
        let linked = dotGit.appending(path: "worktrees")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: linked.path)) ?? []).sorted()
        let stamps = names.map { name in "\(name) \(stamp(linked.appending(path: name).appending(path: "HEAD"))) \(stamp(linked.appending(path: name).appending(path: "gitdir")))" }
        return ([stamp(dotGit.appending(path: "HEAD")), stamp(linked)] + stamps).joined(separator: "\n")
    }
}
