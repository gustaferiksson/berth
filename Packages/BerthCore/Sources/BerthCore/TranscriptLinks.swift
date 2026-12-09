import Foundation

// Claude Code records chain through parentUuid; every record starts with it and ends with its own uuid
enum TranscriptLinks {
    private static let parentPrefix = Data(#"{"parentUuid":"#.utf8)
    private static let uuidKey = Data(#""uuid":""#.utf8)
    private static let quote = UInt8(ascii: "\"")
    private static let tailBytes = 2048
    private static let maxHops = 10_000

    static func link(of line: Data) -> (uuid: String, parent: String?)? {
        guard line.starts(with: parentPrefix) else { return nil }

        let afterPrefix = line.index(line.startIndex, offsetBy: parentPrefix.count)
        let parent = line[afterPrefix] == quote ? value(in: line, from: line.index(after: afterPrefix)) : nil
        let tail = line.index(line.endIndex, offsetBy: -min(tailBytes, line.count))
        guard let key = line.range(of: uuidKey, options: .backwards, in: tail..<line.endIndex), let uuid = value(in: line, from: key.upperBound) else { return nil }

        return (uuid, parent)
    }

    // The closest ancestor that produced an entry, the id where the walk leaves the window, or nil at a root
    static func nearestEntryAncestor(of parent: String?, links: [String: String?], entryRecords: Set<String>) -> String? {
        var current = parent
        var hops = 0
        while let id = current, !entryRecords.contains(id), let next = links[id], hops < maxHops {
            current = next
            hops += 1
        }
        return current
    }

    private static func value(in line: Data, from start: Data.Index) -> String? {
        guard let end = line[start...].firstIndex(of: quote) else { return nil }

        return String(decoding: line[start..<end], as: UTF8.self)
    }
}
