import Foundation

/// A path on another Mac, written so that it never matches a folder on this one.
public enum MachinePath {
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
        guard let (machine, path) = split(path) else { return (path as NSString).abbreviatingWithTildeInPath }

        return "\(path.replacing(/^\/Users\/[^\/]+/, with: "~", maxReplacements: 1)) on \(machine)"
    }

    public static func isElsewhere(_ path: String) -> Bool {
        path.hasPrefix(marker)
    }
}
