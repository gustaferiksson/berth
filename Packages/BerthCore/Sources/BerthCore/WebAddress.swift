import Foundation

public enum WebAddress {
    public static let agentURLError = "Pass one http or https URL, or a path to a local file"

    public static func allows(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.user == nil else { return false }

        return url.host(percentEncoded: false)?.isEmpty == false
    }

    public static func agentURL(_ text: String, relativeTo directory: String) -> URL? {
        if let url = URL(string: text), allows(url) { return url }

        return localFile(text, relativeTo: directory)
    }

    public static func localFile(_ text: String, relativeTo directory: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let path: String
        if trimmed.lowercased().hasPrefix("file://") {
            guard let url = URL(string: trimmed), url.isFileURL, [nil, "", "localhost"].contains(url.host(percentEncoded: false)) else { return nil }

            path = url.path(percentEncoded: false)
        } else if trimmed.firstMatch(of: /^[A-Za-z][A-Za-z0-9+.\-]*:/) != nil {
            return nil
        } else {
            path = (trimmed as NSString).expandingTildeInPath
        }

        var file = URL(filePath: path, relativeTo: URL(filePath: directory, directoryHint: .isDirectory)).standardizedFileURL
        if (try? file.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { file = file.appending(path: "index.html") }
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }

        return file
    }

    public static func resolve(_ text: String, searchTemplate: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        return address(for: trimmed) ?? search(for: trimmed, template: searchTemplate)
    }

    static func address(for text: String) -> URL? {
        if let url = URL(string: text), allows(url) || ["about", "file"].contains(url.scheme?.lowercased()) { return url }
        if text.hasPrefix("/") || text.hasPrefix("~/"), let file = localFile(text, relativeTo: "/") { return file }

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
