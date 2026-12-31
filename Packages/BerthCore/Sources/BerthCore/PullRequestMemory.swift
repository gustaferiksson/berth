import Foundation

public struct PullRequestMemory: Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public let repository: String
        public let number: Int
        public let root: String?
        public var isUnlinked: Bool?

        public var link: PullRequestLink { PullRequestLink(repository: repository, number: number) }
    }

    public static let limit = 100

    private var entries: [String: [Entry]]

    public init(storage: String?) {
        entries = storage.flatMap { try? JSONDecoder().decode([String: [Entry]].self, from: Data($0.utf8)) } ?? [:]
    }

    public var storage: String {
        String(decoding: (try? JSONEncoder().encode(entries)) ?? Data("{}".utf8), as: UTF8.self)
    }

    public func isFull(_ session: String) -> Bool {
        (entries[session] ?? []).count { $0.isUnlinked != true } >= Self.limit
    }

    public func isUnlinked(_ link: PullRequestLink, of session: String) -> Bool {
        entries[session]?.contains { $0.isUnlinked == true && Self.same($0.link, link) } ?? false
    }

    public func rooted(of session: String) -> [Entry] {
        (entries[session] ?? []).filter { $0.root != nil && $0.isUnlinked != true }
    }

    public var roots: Set<String> {
        Set(entries.values.flatMap { $0.compactMap(\.root) })
    }

    public mutating func merged(_ links: [PullRequestLink], of session: String) -> [PullRequestLink] {
        let known = entries[session] ?? []
        let unlinked = known.filter { $0.isUnlinked == true }
        let links = links.filter { link in !unlinked.contains { Self.same($0.link, link) } }
        let fresh = links.map { link in Entry(repository: link.repository, number: link.number, root: known.first { Self.same($0.link, link) }?.root) }
        let kept = Array((fresh + known.filter { old in old.isUnlinked != true && !links.contains { Self.same(old.link, $0) } }).prefix(Self.limit))
        let stored = kept + unlinked
        if !stored.isEmpty, stored != known { entries[session] = stored }
        return kept.map(\.link)
    }

    public mutating func add(_ link: PullRequestLink, root: String, to session: String) {
        let others = (entries[session] ?? []).filter { !Self.same($0.link, link) }
        entries[session] = Array(([Entry(repository: link.repository, number: link.number, root: root)] + others).prefix(Self.limit))
    }

    public mutating func setUnlinked(_ isUnlinked: Bool, _ link: PullRequestLink, of session: String) {
        var stored = entries[session] ?? []
        if let index = stored.firstIndex(where: { Self.same($0.link, link) }) {
            stored[index].isUnlinked = isUnlinked ? true : nil
        } else {
            stored.append(Entry(repository: link.repository, number: link.number, root: nil, isUnlinked: isUnlinked ? true : nil))
        }
        entries[session] = stored
    }

    public mutating func move(_ old: String, to new: String) {
        guard let moved = entries.removeValue(forKey: old) else { return }

        let existing = entries[new] ?? []
        entries[new] = Array((existing + moved.filter { entry in !existing.contains { Self.same($0.link, entry.link) } }).prefix(Self.limit))
    }

    public mutating func copy(_ source: String, to child: String) {
        guard let copied = entries[source] else { return }

        entries[child] = copied
    }

    public mutating func prune(keeping sessions: Set<String>) {
        entries = entries.filter { sessions.contains($0.key) }
    }

    private static func same(_ first: PullRequestLink, _ second: PullRequestLink) -> Bool {
        first.number == second.number && first.repository.lowercased() == second.repository.lowercased()
    }
}
