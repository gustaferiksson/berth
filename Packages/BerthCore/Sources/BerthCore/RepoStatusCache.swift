import Foundation

public struct RepoStatusCache<PullRequest: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public struct Summary: Codable, Equatable, Sendable {
        public var branch: String
        public var base: String?
        public var ahead: Int
        public var behind: Int
        public var changedFiles: Int
        public var fingerprint: String?

        public init(branch: String, base: String?, ahead: Int, behind: Int, changedFiles: Int, fingerprint: String?) {
            self.branch = branch
            self.base = base
            self.ahead = ahead
            self.behind = behind
            self.changedFiles = changedFiles
            self.fingerprint = fingerprint
        }
    }

    public struct Lookup: Codable, Equatable, Sendable {
        public var repository: String
        public var pullRequest: PullRequest?
        public var state: PullRequestState?
        public var fetchedAt: Date

        public init(repository: String, pullRequest: PullRequest?, state: PullRequestState?, fetchedAt: Date) {
            self.repository = repository
            self.pullRequest = pullRequest
            self.state = state
            self.fetchedAt = fetchedAt
        }
    }

    public static var schema: Int { 1 }
    public static var openLifetime: TimeInterval { 240 }
    public static var settledLifetime: TimeInterval { 6 * 3600 }
    public static var retention: TimeInterval { 30 * 24 * 3600 }

    public var schemaVersion = Self.schema
    public var summaries: [String: Summary] = [:]
    public var branches: [String: Lookup] = [:]
    public var numbers: [String: Lookup] = [:]

    public init() {}

    public static func branchKey(repository: String, branch: String) -> String {
        "\(repository.lowercased())\u{1F}\(branch)"
    }

    public static func numberKey(repository: String, number: Int) -> String {
        "\(repository.lowercased())#\(number)"
    }

    public static func isFresh(_ lookup: Lookup, now: Date) -> Bool {
        let lifetime = lookup.state.map { [.open, .draft].contains($0) ? openLifetime : settledLifetime } ?? openLifetime
        return now.timeIntervalSince(lookup.fetchedAt) < lifetime
    }

    public static func fingerprint(ofRepositoryAt folder: String, base: String? = nil) -> String? {
        let dotGit = URL(filePath: folder).appending(path: ".git")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit.path, isDirectory: &isDirectory) else { return nil }

        let directory: URL
        let common: URL
        if isDirectory.boolValue {
            directory = dotGit
            common = dotGit
        } else {
            guard let pointer = try? String(contentsOf: dotGit, encoding: .utf8), pointer.hasPrefix("gitdir: ") else { return nil }

            directory = URL(filePath: pointer.dropFirst("gitdir: ".count).trimmingCharacters(in: .whitespacesAndNewlines))
            let relative = (try? String(contentsOf: directory.appending(path: "commondir"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
            common = relative.map { URL(filePath: $0, relativeTo: directory).standardizedFileURL } ?? directory
        }
        let head = ((try? String(contentsOf: directory.appending(path: "HEAD"), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let refs = [head.hasPrefix("ref: ") ? String(head.dropFirst("ref: ".count)) : nil, base.map { "refs/remotes/\($0)" }].compactMap(\.self)
        let watched = [directory.appending(path: "index"), common.appending(path: "packed-refs")] + refs.map { common.appending(path: $0) }
        let stamps = watched.map { url in
            (try? FileManager.default.attributesOfItem(atPath: url.path)).map { "\(($0[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)/\($0[.size] as? Int ?? 0)" } ?? "-"
        }
        return ([head] + stamps).joined(separator: "|")
    }

    public mutating func prune(now: Date) {
        let kept = { (lookup: Lookup) in now.timeIntervalSince(lookup.fetchedAt) < Self.retention }
        branches = branches.filter { kept($0.value) }
        numbers = numbers.filter { kept($0.value) }
        summaries = summaries.filter { MachinePath.isElsewhere($0.key) || FileManager.default.fileExists(atPath: $0.key) }
    }

    public static func load(from url: URL) -> Self {
        guard let data = try? Data(contentsOf: url), let cache = try? JSONDecoder().decode(Self.self, from: data), cache.schemaVersion == schema else { return Self() }

        return cache
    }

    public func save(to url: URL) {
        guard let data = try? JSONEncoder().encode(self) else { return }

        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
