import Foundation

public enum TailscaleServe {
    public static let installPaths = [
        "/opt/homebrew/bin/tailscale",
        "/usr/local/bin/tailscale",
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
    ]

    private struct Config: Decodable {
        let web: [String: Site]

        struct Site: Decodable {
            let handlers: [String: Handler]

            enum CodingKeys: String, CodingKey { case handlers = "Handlers" }
        }

        struct Handler: Decodable {
            let proxy: String?

            enum CodingKeys: String, CodingKey { case proxy = "Proxy" }
        }

        enum CodingKeys: String, CodingKey { case web = "Web" }
    }

    public static func address(inServeStatus json: Data, proxying port: UInt16) -> String? {
        guard let config = try? JSONDecoder().decode(Config.self, from: json) else { return nil }

        let hosts = config.web.filter { $0.value.handlers.values.contains { proxiesLocally($0.proxy, port: port) } }.keys.sorted()
        guard let host = hosts.first, let url = URL(string: "wss://\(host)"), let name = url.host() else { return nil }

        let trimmed = name.hasSuffix(".") ? String(name.dropLast()) : name
        return "wss://\(trimmed)" + (url.port.map { $0 == 443 ? "" : ":\($0)" } ?? "")
    }

    private static func proxiesLocally(_ proxy: String?, port: UInt16) -> Bool {
        guard let proxy, let url = URL(string: proxy.contains("://") ? proxy : "http://\(proxy)") else { return false }

        return url.port == Int(port) && ["127.0.0.1", "localhost", "::1"].contains(url.host())
    }
}
