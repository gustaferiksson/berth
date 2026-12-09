import Foundation

public enum FileCompletion {
    public static func matching(_ query: String, in files: [String], limit: Int) -> [String] {
        let scored = files.compactMap { path -> (path: String, score: Int)? in
            FuzzyMatch.score(query, name: String(path.split(separator: "/").last ?? ""), path: path).map { (path, $0) }
        }
        return scored.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.path.count != rhs.path.count { return lhs.path.count < rhs.path.count }
            return lhs.path < rhs.path
        }
        .prefix(limit).map(\.path)
    }

    public static func insertion(for path: String) -> String {
        "@" + path.replacing(" ", with: "\\ ") + " "
    }
}

#if os(macOS)
public extension FileCompletion {
    static let maxFiles = 20_000

    static func list(in folder: String) async -> [String] {
        if let files = try? await ReviewGit.files(in: folder) { return Array(files.prefix(maxFiles)) }

        return await Task.detached { walk(folder) }.value
    }

    private static func walk(_ folder: String) -> [String] {
        let root = URL(filePath: folder, directoryHint: .isDirectory)
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }

        var files: [String] = []
        for case let url as URL in walker {
            if url.lastPathComponent == "node_modules" { walker.skipDescendants() }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }

            files.append(String(url.path.dropFirst(root.path.count + 1)))
            if files.count >= maxFiles { break }
        }
        return files.sorted()
    }
}
#endif
