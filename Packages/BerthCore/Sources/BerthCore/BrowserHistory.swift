import Foundation

public struct BrowserHistoryEntry: Codable, Equatable, Sendable, Identifiable {
    public let url: URL
    public fileprivate(set) var title: String
    public let visitCount: Int
    public let lastVisit: Date
    public var id: String { url.absoluteString }
}

public struct BrowserHistoryDay: Equatable, Sendable, Identifiable {
    public let day: Date
    public let entries: [BrowserHistoryEntry]
    public var id: Date { day }
}

public struct BrowserHistory: Codable, Equatable, Sendable {
    public static let limit = 5000
    public private(set) var entries: [BrowserHistoryEntry] = []

    public init() {}

    public mutating func record(url: URL, title: String, at date: Date) {
        guard let url = url.historyURL else { return }

        let id = url.absoluteString
        let previous = entries.firstIndex { $0.id == id }.map { entries.remove(at: $0) }
        let entry = BrowserHistoryEntry(
            url: url,
            title: title.isEmpty ? previous?.title ?? "" : title,
            visitCount: (previous?.visitCount ?? 0) + 1,
            lastVisit: date
        )
        let index = entries.firstIndex { $0.lastVisit <= date } ?? entries.endIndex
        entries.insert(entry, at: index)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
    }

    public mutating func setTitle(_ title: String, for url: URL) {
        guard !title.isEmpty, let id = url.historyURL?.absoluteString, let index = entries.firstIndex(where: { $0.id == id }) else { return }

        entries[index].title = title
    }

    public mutating func remove(ids: Set<String>) {
        entries.removeAll { ids.contains($0.id) }
    }

    public mutating func clear() {
        entries.removeAll()
    }

    public func entries(matching query: String) -> [BrowserHistoryEntry] {
        let tokens = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !tokens.isEmpty else { return entries }

        return entries.filter { entry in
            let title = entry.title.lowercased()
            let address = entry.url.addressWithoutScheme.lowercased()
            return tokens.allSatisfy { title.contains($0) || address.contains($0) }
        }
    }

    public func days(matching query: String, calendar: Calendar = .current) -> [BrowserHistoryDay] {
        Dictionary(grouping: entries(matching: query)) { calendar.startOfDay(for: $0.lastVisit) }
            .map { BrowserHistoryDay(day: $0.key, entries: $0.value) }
            .sorted { $0.day > $1.day }
    }
}

public enum BrowserSuggestions {
    public struct OpenTab: Equatable, Sendable {
        public let id: String
        public let url: URL
        public let title: String

        public init(id: String, url: URL, title: String) {
            self.id = id
            self.url = url
            self.title = title
        }
    }

    public enum Kind: Equatable, Sendable {
        case openTab(id: String)
        case history
        case url
        case search
    }

    public struct Item: Equatable, Sendable, Identifiable {
        public let kind: Kind
        public let title: String
        public let url: URL
        public let id: String
    }

    public struct Result: Equatable, Sendable {
        public let items: [Item]
        public let completion: String?
    }

    public static func suggestions(for text: String, history: BrowserHistory, openTabs: [OpenTab], searchTitle: String, searchTemplate: String, now: Date = .now, limit: Int = 8) -> Result {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, limit > 0 else { return Result(items: [], completion: nil) }

        let prefix = query[...].withoutWWW
        let lowercasedPrefix = prefix.lowercased()
        let tabURLs = Set(openTabs.map(\.url))
        let tabs = openTabs.lazy.filter { tab in
            tab.title.localizedCaseInsensitiveContains(query) || tab.url.absoluteString.localizedCaseInsensitiveContains(query)
        }.prefix(2)
        var items: [Item] = tabs.map { Item(kind: .openTab(id: $0.id), title: $0.title, url: $0.url, id: "tab:\($0.id)") }

        let visits = history.entries(matching: query).filter { !tabURLs.contains($0.url) }.map { entry in
            let host = entry.url.host(percentEncoded: false) ?? ""
            let hostPrefix = !prefix.isEmpty && host[...].withoutWWW.lowercased().hasPrefix(lowercasedPrefix)
            let days = max(0, now.timeIntervalSince(entry.lastVisit)) / 86_400
            return (entry: entry, hostPrefix: hostPrefix, score: Double(entry.visitCount) / (1 + days / 7))
        }.sorted { lhs, rhs in
            if lhs.hostPrefix != rhs.hostPrefix { return lhs.hostPrefix }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.entry.lastVisit > rhs.entry.lastVisit
        }
        items += visits.prefix(5).map { visit in
            Item(kind: .history, title: visit.entry.title, url: visit.entry.url, id: "history:\(visit.entry.id)")
        }

        let searchURL = WebAddress.search(for: query, template: searchTemplate)
        let candidateLimit = limit - (searchURL == nil ? 0 : 1)
        if let url = WebAddress.address(for: query), candidateLimit > (items.isEmpty ? 0 : 1) {
            items = Array(items.prefix(candidateLimit - 1))
            items.append(Item(kind: .url, title: text, url: url, id: "url"))
        } else {
            items = Array(items.prefix(candidateLimit))
        }
        if let searchURL {
            items.append(Item(kind: .search, title: "Search \(searchTitle) for \(text)", url: searchURL, id: "search"))
        }

        return Result(items: items, completion: completion(for: text, prefix: prefix, top: items.first))
    }

    private static func completion(for text: String, prefix: Substring, top: Item?) -> String? {
        guard let top, top.kind != .search, top.kind != .url, !prefix.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }

        if let slash = prefix.firstIndex(of: "/") {
            guard top.kind == .history else { return nil }

            let address = top.url.addressWithoutScheme.withoutWWW
            let typedPath = prefix[slash...]
            guard let hostMatch = address.range(of: prefix[..<slash], options: [.anchored, .caseInsensitive]) else { return nil }

            let path = address[hostMatch.upperBound...]
            guard path.hasPrefix(typedPath), path.count > typedPath.count else { return nil }

            return text + path.dropFirst(typedPath.count)
        }

        guard let host = top.url.host(percentEncoded: false) else { return nil }

        let candidate = host[...].withoutWWW
        guard let match = candidate.range(of: prefix, options: [.anchored, .caseInsensitive]), match.upperBound != candidate.endIndex else { return nil }

        return text + candidate[match.upperBound...]
    }
}

private extension URL {
    var historyURL: URL? {
        guard WebAddress.allows(self), var components = URLComponents(url: self, resolvingAgainstBaseURL: true) else { return nil }

        components.fragment = nil
        return components.url
    }

    var addressWithoutScheme: Substring {
        absoluteString.dropFirst(scheme.map { $0.count + 3 } ?? 0)
    }
}

private extension Substring {
    var withoutWWW: Substring {
        lowercased().hasPrefix("www.") ? dropFirst(4) : self
    }
}
