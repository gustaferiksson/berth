import Foundation

public enum SettingsSearch {
    public struct Hit: Identifiable, Sendable {
        public let entry: SettingEntry
        public let section: SettingSection
        public let page: SettingsPage
        public let score: Int

        public var id: SettingID { entry.id }
    }

    public struct PageHits: Identifiable, Sendable {
        public let page: SettingsPage
        public let hits: [Hit]

        public var id: SettingsPageID { page.id }
    }

    public static func results(for query: String) -> [Hit] {
        let words = tokens(query)
        guard !words.isEmpty else { return [] }

        let phrase = words.joined(separator: " ")
        return SettingsIndex.locations.enumerated().compactMap { index, location -> (Hit, Int)? in
            guard let score = score(words, phrase: phrase, location: location) else { return nil }

            return (Hit(entry: location.entry, section: location.section, page: location.page, score: score), index)
        }
        .sorted { $0.0.score != $1.0.score ? $0.0.score > $1.0.score : $0.1 < $1.1 }
        .map(\.0)
    }

    public static func groups(for query: String) -> [PageHits] {
        let hits = results(for: query)
        let pages = hits.reduce(into: [SettingsPageID]()) { if !$0.contains($1.page.id) { $0.append($1.page.id) } }
        return pages.map { id in PageHits(page: SettingsIndex.page(id), hits: hits.filter { $0.page.id == id }) }
    }

    static func tokens(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func score(_ words: [String], phrase: String, location: SettingLocation) -> Int? {
        let entry = location.entry
        let title = tokens(entry.title)
        let keywords = entry.keywords.map(tokens)
        let places = tokens([location.section.title, location.page.trail].compactMap(\.self).joined(separator: " "))
        let detail = tokens(entry.detail)
        let key = entry.key?.lowercased() ?? ""
        var total = title.joined(separator: " ").hasPrefix(phrase) ? 15 : 0
        for word in words {
            let best = [
                match(word, in: title, weight: 10, fuzzy: true),
                keywords.compactMap { match(word, in: $0, weight: 7, fuzzy: true) }.max(),
                match(word, in: places, weight: 4, fuzzy: false),
                match(word, in: detail, weight: 2, fuzzy: false),
                key.contains(word) ? 4 : nil,
            ].compactMap(\.self).max()
            guard let best else { return nil }

            total += best
        }
        return total
    }

    private static func match(_ word: String, in text: [String], weight: Int, fuzzy: Bool) -> Int? {
        if text.contains(word) { return weight * 4 }
        if text.contains(where: { $0.hasPrefix(word) }) { return weight * 3 }
        if text.joined(separator: " ").contains(word) { return weight * 2 }
        guard fuzzy, word.count >= 3 else { return nil }

        let fromWordStart = text.indices.contains { text[$0].first == word.first && FuzzyMatch.isSubsequence(word, of: text[$0...].joined()) }
        return fromWordStart ? weight : nil
    }
}
