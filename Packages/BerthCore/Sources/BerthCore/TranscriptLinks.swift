import Foundation

// Claude Code records chain through parentUuid; every record starts with it and has its own top-level uuid somewhere after the message
enum TranscriptLinks {
    private static let parentPrefix = Data(#"{"parentUuid":"#.utf8)
    private static let uuidKey = Array("uuid".utf8)
    private static let quote = UInt8(ascii: "\"")
    private static let backslash = UInt8(ascii: "\\")
    private static let colon = UInt8(ascii: ":")
    private static let maxHops = 10_000

    static func link(of line: Data) -> (uuid: String, parent: String?)? {
        guard line.starts(with: parentPrefix) else { return nil }

        let afterPrefix = line.index(line.startIndex, offsetBy: parentPrefix.count)
        let parent = line[afterPrefix] == quote ? line[line.index(after: afterPrefix)...].firstIndex(of: quote).map { String(decoding: line[line.index(after: afterPrefix)..<$0], as: UTF8.self) } : nil
        return topLevelUUID(in: line).map { ($0, parent) }
    }

    // Walks the record once, skipping nested values, because the uuid can follow a multi-megabyte toolUseResult that holds uuids of its own
    private static func topLevelUUID(in line: Data) -> String? {
        line.withUnsafeBytes { bytes in
            var depth = 0
            var index = 0
            while index < bytes.count {
                let byte = bytes[index]
                if byte == UInt8(ascii: "{") || byte == UInt8(ascii: "[") {
                    depth += 1
                } else if byte == UInt8(ascii: "}") || byte == UInt8(ascii: "]") {
                    depth -= 1
                } else if byte == quote {
                    let start = index + 1
                    index = start
                    while index < bytes.count, bytes[index] != quote { index += bytes[index] == backslash ? 2 : 1 }

                    let isKey = index + 1 < bytes.count && bytes[index + 1] == colon
                    if depth == 1, isKey, bytes[start..<min(index, bytes.count)].elementsEqual(uuidKey), index + 2 < bytes.count, bytes[index + 2] == quote {
                        let valueStart = index + 3
                        guard let end = bytes[valueStart...].firstIndex(of: quote) else { return nil }

                        return String(decoding: bytes[valueStart..<end], as: UTF8.self)
                    }
                }
                index += 1
            }
            return nil
        }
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
}
