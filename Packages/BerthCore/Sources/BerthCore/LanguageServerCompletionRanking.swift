import Foundation

public enum LanguageServerCompletionRanking {
    public struct Result: Sendable, Equatable {
        public let items: [LanguageServerCompletionItem]
        public let selected: Int
    }

    private static let unreachable = Int.min / 4
    private static let base = 10
    private static let exactCase = 2
    private static let wordStart = 20
    private static let consecutive = 12
    private static let gap = 3
    private static let prefix = 60
    private static let exactCasePrefix = 20
    private static let whole = 40

    public static func rank(_ items: [LanguageServerCompletionItem], word: String, limit: Int = 200) -> Result {
        let scored = items.compactMap { item in score(of: word, in: item.filterText ?? item.label).map { (item: item, score: $0) } }
        let sorted = scored.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }

            return (lhs.item.sortText, lhs.item.label) < (rhs.item.sortText, rhs.item.label)
        }.prefix(limit)
        let best = sorted.first?.score
        let selected = sorted.firstIndex { $0.score == best && $0.item.isPreselected } ?? 0
        return Result(items: sorted.map(\.item), selected: selected)
    }

    public static func score(of word: String, in candidate: String) -> Int? {
        let pattern = Array(word.unicodeScalars)
        let text = Array(candidate.unicodeScalars)
        guard !pattern.isEmpty else { return 0 }
        guard pattern.count <= text.count else { return nil }

        let lowerPattern = pattern.map(lowered)
        let lowerText = text.map(lowered)
        let starts = text.indices.map { isWordStart(text, at: $0) }
        var previous = [Int](repeating: unreachable, count: text.count)
        for index in text.indices where lowerText[index] == lowerPattern[0] && starts[index] {
            previous[index] = bonus(text[index], pattern[0], starts[index]) - min(2 * index, 10)
        }
        for step in 1..<pattern.count {
            var current = [Int](repeating: unreachable, count: text.count)
            var skipped = unreachable
            for index in text.indices {
                if index >= 2 { skipped = max(skipped, previous[index - 2]) - gap }
                guard lowerText[index] == lowerPattern[step] else { continue }

                var from = skipped
                if index >= 1, previous[index - 1] > unreachable / 2 { from = max(from, previous[index - 1] + consecutive) }
                if from > unreachable / 2 { current[index] = from + bonus(text[index], pattern[step], starts[index]) }
            }
            previous = current
        }
        guard let matched = previous.max(), matched > unreachable / 2 else { return nil }

        var total = matched - (text.count - pattern.count)
        if lowerText.starts(with: lowerPattern) {
            total += prefix
            if text.starts(with: pattern) { total += exactCasePrefix }
            if text.count == pattern.count { total += whole }
        }
        return total
    }

    private static func bonus(_ text: Unicode.Scalar, _ pattern: Unicode.Scalar, _ isStart: Bool) -> Int {
        base + (text == pattern ? exactCase : 0) + (isStart ? wordStart : 0)
    }

    private static func lowered(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        scalar.properties.lowercaseMapping.unicodeScalars.count == 1 ? scalar.properties.lowercaseMapping.unicodeScalars.first ?? scalar : scalar
    }

    private static func isWordStart(_ text: [Unicode.Scalar], at index: Int) -> Bool {
        guard index > 0 else { return true }

        let current = text[index]
        let previous = text[index - 1]
        guard CharacterSet.alphanumerics.contains(previous) else { return true }

        let isUpper = current.properties.isUppercase
        if isUpper, previous.properties.isLowercase || CharacterSet.decimalDigits.contains(previous) { return true }

        return isUpper && previous.properties.isUppercase && index + 1 < text.count && text[index + 1].properties.isLowercase
    }
}
