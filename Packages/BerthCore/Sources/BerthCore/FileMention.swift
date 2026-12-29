import Foundation

public struct FileMention: Sendable, Hashable, Identifiable {
    public let path: String
    public let exists: Bool

    public var id: String { path }

    public var name: String { URL(filePath: path).lastPathComponent }

    public var folder: String { URL(filePath: path).deletingLastPathComponent().path }
}

public enum FileMentions {
    public struct Occurrence: Sendable, Equatable {
        public let token: Substring
        public let mention: FileMention
    }

    private static let trailingPunctuation = Set(".,;:!?)]}'\"")
    private static let pathPrefixes = ["/", "~/", "./", "../"]
    private static let maxWords = 32

    public static func resolve(_ entry: RemoteEntry, folder: String, exists: (String) -> (exists: Bool, isDirectory: Bool) = { path in
        var isDirectory = ObjCBool(false)
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
        return (exists, isDirectory.boolValue)
    }) -> RemoteEntry {
        guard entry.kind == .prompt, entry.name != "bash", entry.name != "slash", entry.text.contains("@") else { return entry }

        var directories: Set<String> = []
        let mentions = PromptTextPart.prose(in: entry.text).flatMap { prose in
            extract(from: prose, folder: folder) { path in
                let status = exists(path)
                if status.exists, status.isDirectory { directories.insert(path) }
                return status.exists
            }.occurrences.map { occurrence in
                let mention = occurrence.mention
                return RemoteMention(token: String(occurrence.token), name: mention.name, exists: mention.exists, isDirectory: directories.contains(mention.path))
            }
        }
        var entry = entry
        entry.mentions = mentions.isEmpty ? nil : mentions
        return entry
    }

    public static func extract<Source: StringProtocol>(from source: Source, folder: String, exists: (String) -> Bool) -> (text: String, occurrences: [Occurrence]) where Source.SubSequence == Substring {
        let text = source[...]
        let base = text.base
        var occurrences: [Occurrence] = []
        var index = text.startIndex

        while index < text.endIndex {
            defer { index = text.index(after: index) }
            guard text[index] == "@", index == base.startIndex || base[base.index(before: index)].isWhitespace else { continue }

            let start = text.index(after: index)
            guard start < text.endIndex, !text[start].isWhitespace else { continue }

            let line = text[start...].prefix { !$0.isNewline }
            guard let (mention, end) = resolve(line, folder: folder, exists: exists) else { continue }

            occurrences.append(Occurrence(token: text[index..<end], mention: mention))
            index = text.index(before: end)
        }
        return (String(text), occurrences)
    }

    /// The mentions found by the Mac that has the files. Like there, only prose counts, not the same path in a code block before it.
    public static func occurrences(of mentions: [RemoteMention], in text: String, folder: String) -> [Occurrence] {
        var occurrences: [Occurrence] = []
        var prose = PromptTextPart.prose(in: text)
        for mention in mentions {
            guard let index = prose.firstIndex(where: { $0.contains(mention.token) }), let range = prose[index].range(of: mention.token) else { continue }

            let path = elsewherePath(String(mention.token.dropFirst()), folder: folder)
            occurrences.append(Occurrence(token: prose[index][range], mention: FileMention(path: path, exists: mention.exists)))
            prose[index] = prose[index][range.upperBound...]
            prose.removeFirst(index)
        }
        return occurrences
    }

    // A home folder there is unknown here, so its paths stay as typed.
    private static func elsewherePath(_ raw: String, folder: String) -> String {
        let path = raw.hasPrefix("~") ? "/\(raw)" : absolutePath(raw, folder: folder)
        guard let machine = MachinePath.split(folder)?.machine, !MachinePath.isElsewhere(path) else { return path }

        return MachinePath.wrapped(path, on: machine)
    }

    private static func resolve(_ line: Substring, folder: String, exists: (String) -> Bool) -> (FileMention, String.Index)? {
        let ends = line.indices.filter { line[$0].isWhitespace }.prefix(maxWords - 1) + [line.endIndex]
        for end in ends.reversed() {
            let candidate = line[..<end]
            for shown in [candidate, candidate.trimmingTrailing(trailingPunctuation)] where !shown.isEmpty {
                let path = absolutePath(String(shown), folder: folder)
                if exists(path) { return (FileMention(path: path, exists: true), shown.endIndex) }
            }
        }

        guard pathPrefixes.contains(where: line.hasPrefix),
              let token = line.prefixMatch(of: /(?:\\ |[^\s])+/) else { return nil }

        let word = token.output.trimmingTrailing(trailingPunctuation)
        guard word.count > 1 else { return nil }

        return (FileMention(path: absolutePath(String(word), folder: folder), exists: false), word.endIndex)
    }

    private static func absolutePath(_ raw: String, folder: String) -> String {
        let unescaped = raw.replacing("\\ ", with: " ")
        let expanded = (unescaped as NSString).expandingTildeInPath
        return URL(filePath: expanded, relativeTo: URL(filePath: folder, directoryHint: .isDirectory)).standardizedFileURL.path
    }
}

private extension Substring {
    func trimmingTrailing(_ characters: Set<Character>) -> Substring {
        var result = self
        while let last = result.last, characters.contains(last) { result = result.dropLast() }
        return result
    }
}
