import Foundation

/// A path on another Mac, written so that it never matches a folder on this one.
public nonisolated enum MachinePath {
    private static let marker = "/@"

    public static func wrapped(_ path: String, on machine: String) -> String {
        path.hasPrefix(marker) ? path : marker + machine + path
    }

    public static func split(_ path: String) -> (machine: String, path: String)? {
        guard path.hasPrefix(marker) else { return nil }

        let rest = path.dropFirst(marker.count)
        let end = rest.firstIndex(of: "/") ?? rest.endIndex
        return end == rest.startIndex ? nil : (String(rest[..<end]), end == rest.endIndex ? "/" : String(rest[end...]))
    }

    public static func placed(_ path: String, like other: String) -> String {
        split(other).map { wrapped(path, on: $0.machine) } ?? path
    }

    public static func unwrapped(_ path: String) -> String {
        split(path)?.path ?? path
    }

    public static func display(_ path: String) -> String {
        split(path).map { "\(abbreviated(path)) on \($0.machine)" } ?? abbreviated(path)
    }

    public static func abbreviated(_ path: String) -> String {
        split(path)?.path.replacing(/^\/Users\/[^\/]+/, with: "~", maxReplacements: 1) ?? (path as NSString).abbreviatingWithTildeInPath
    }

    public static func isElsewhere(_ path: String) -> Bool {
        path.hasPrefix(marker)
    }

    public static func isTemporary(_ path: String) -> Bool {
        ["private", "tmp", "var"].contains(path.split(separator: "/").first)
    }
}
