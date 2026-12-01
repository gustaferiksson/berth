import Foundation

public enum ModelName {
    public static func display(_ id: String) -> String {
        let parts = id.split(separator: "-").filter { $0 != "claude" && !($0.count == 8 && Int($0) != nil) }
        let name = parts.filter { Int($0) == nil }.map(\.capitalized).joined(separator: " ")
        let version = parts.filter { Int($0) != nil }.joined(separator: ".")
        return name + (version.isEmpty ? "" : " " + version)
    }
}

public enum AdvisorModel {
    public static func load(claudeDirectory: URL, folder: String?) -> String? {
        let project = folder.map { URL(filePath: $0).appending(path: ".claude") }
        let settings = [project?.appending(path: "settings.local.json"), project?.appending(path: "settings.json"), claudeDirectory.appending(path: "settings.json")].compactMap { $0.flatMap { try? Data(contentsOf: $0) } }
        let catalogDirectory = claudeDirectory.appending(path: "cache/model-catalog")
        let catalogs = ((try? FileManager.default.contentsOfDirectory(at: catalogDirectory, includingPropertiesForKeys: nil)) ?? []).compactMap { try? Data(contentsOf: $0) }
        return name(settings: settings, catalogs: catalogs)
    }

    static func name(settings: [Data], catalogs: [Data]) -> String? {
        let setting = settings.lazy.compactMap { (try? JSONSerialization.jsonObject(with: $0) as? [String: Any])?["advisorModel"] as? String }.first { !$0.isEmpty }
        guard let setting else { return nil }
        guard !setting.hasPrefix("claude-") else { return ModelName.display(setting) }

        let ids = catalogs
            .compactMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            .flatMap { (($0["catalog"] as? [String: Any])?["config"] as? [String: Any])?["models"] as? [[String: Any]] ?? [] }
            .compactMap { $0["id"] as? String }
            .filter { $0.hasPrefix("claude-\(setting)-") }
        let newest = ids.max { version($0).lexicographicallyPrecedes(version($1)) }
        return ModelName.display(newest ?? "claude-\(setting)")
    }

    private static func version(_ id: String) -> [Int] {
        id.split(separator: "-").filter { $0.count != 8 }.compactMap { Int($0) }
    }
}
