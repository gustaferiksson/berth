import Foundation

public enum LinkDestination {
    case berth, system

    public static func resolve(_ url: URL) -> Self {
        guard WebAddress.allows(url) else { return .system }

        let host = url.host(percentEncoded: false)?.lowercased()
        return host == "github.com" || host == "www.github.com" ? .berth : .system
    }
}
