import Foundation

public enum CodexTrust {
    public static func isTrusted(_ folder: String, repositoryRoot: String?, config: String) -> Bool {
        let trusted = trustedProjects(in: config)

        return trusted.contains(folder) || repositoryRoot.map(trusted.contains) == true
    }

    private static func trustedProjects(in config: String) -> Set<String> {
        var trusted: Set<String> = []
        var current: String?
        for rawLine in config.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                current = projectPath(inHeader: line)
                continue
            }
            guard let current, line.hasPrefix("trust_level") else { continue }

            let value = line.drop { $0 != "=" }.dropFirst().trimmingCharacters(in: .whitespaces)
            if value == "\"trusted\"" || value == "'trusted'" { trusted.insert(current) }
        }
        return trusted
    }

    private static func projectPath(inHeader header: String) -> String? {
        for quote in ["\"", "'"] {
            let prefix = "[projects.\(quote)"
            guard header.hasPrefix(prefix), let end = header.dropFirst(prefix.count).firstIndex(of: Character(quote)) else { continue }

            return String(header[header.index(header.startIndex, offsetBy: prefix.count)..<end])
        }
        return nil
    }
}
