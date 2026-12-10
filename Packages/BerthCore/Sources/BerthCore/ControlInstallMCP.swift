import Foundation

/// Antigravity has no launch-time MCP option, so Berth keeps one global entry in its mcp_config.json.
public extension ControlInstall {
    private static let mcpServerName = "berth"

    private static func mcpRoot(of existing: Data?) throws -> [String: Any] {
        guard let existing, !existing.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) else { return [:] }
        guard let root = (try? JSONSerialization.jsonObject(with: existing)) as? [String: Any] else { throw SettingsError(message: "mcp_config.json isn't a JSON object, so Berth left it alone") }

        return root
    }

    static func mcpConfig(adding existing: Data?, command: String) throws -> Data {
        var root = try mcpRoot(of: existing)
        guard root["mcpServers"] == nil || root["mcpServers"] is [String: Any] else { throw SettingsError(message: "mcp_config.json has mcpServers in a shape Berth doesn't recognise, so it left it alone") }

        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        var entry = servers[mcpServerName] as? [String: Any] ?? [:]
        entry["command"] = command
        entry["args"] = ["mcp"]
        entry["disabled"] = false
        servers[mcpServerName] = entry
        root["mcpServers"] = servers
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    static func mcpCommand(in config: Data?) -> String? {
        guard let root = try? mcpRoot(of: config), let servers = root["mcpServers"] as? [String: Any], let entry = servers[mcpServerName] as? [String: Any] else { return nil }

        return entry["command"] as? String
    }

    /// The inline server definition Claude takes through --mcp-config.
    static func claudeMCPConfig(command: String) -> String {
        let entry: [String: Any] = ["mcpServers": [mcpServerName: ["command": command, "args": ["mcp"]]]]
        return (try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    static func mcpPreview(command: String) -> String {
        (try? mcpConfig(adding: nil, command: command)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
