import Foundation

public enum WebAddress {
    public static func allows(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.user == nil else { return false }

        return url.host(percentEncoded: false)?.isEmpty == false
    }

    public static func resolve(_ text: String, searchTemplate: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        return address(for: trimmed) ?? search(for: trimmed, template: searchTemplate)
    }

    static func address(for text: String) -> URL? {
        if let url = URL(string: text), allows(url) || ["about", "file"].contains(url.scheme?.lowercased()) { return url }

        let looksLikeHost = !text.contains(" ") && (text.contains(".") || text.hasPrefix("localhost") || text.contains(":"))
        let isLoopback = ["localhost", "127.0.0.1", "[::1]"].contains { text.hasPrefix($0) }
        guard looksLikeHost, let url = URL(string: (isLoopback ? "http://" : "https://") + text), allows(url) else { return nil }

        return url
    }

    static func search(for text: String, template: String) -> URL? {
        let query = text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? text
        return URL(string: template.replacing("%s", with: query))
    }
}
