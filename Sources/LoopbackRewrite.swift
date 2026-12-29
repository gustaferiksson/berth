import BerthCore
import Foundation
import WebKit

/// Loads the localhost pages of another Mac under a host of its own, because WebKit never sends localhost to a proxy.
struct LoopbackRewrite {
    private static let activePatterns = NSSelectorFromString("_setActiveContentRuleListActionPatterns:")

    let machine: Machine.ID

    var host: String { "mac-\(machine.uuidString.prefix(8).lowercased()).localhost" }

    /// Nil for a page that isn't on localhost.
    func tunnelled(_ url: URL) -> URL? {
        guard LoopbackURL.allows(url), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }

        parts.host = host
        return parts.url
    }

    func original(_ url: URL) -> URL {
        guard url.host(percentEncoded: false) == host, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }

        parts.host = "localhost"
        return parts.url ?? url
    }

    func redirects() async -> WKContentRuleList? {
        let types = ["child-document", "image", "style-sheet", "script", "font", "raw", "svg-document", "media", "ping", "fetch", "other"]
        let rules = ["^http://localhost[:/]", #"^http://127\.0\.0\.1[:/]"#, #"^http://\[::1\][:/]"#].map { filter in
            ["trigger": ["url-filter": filter, "resource-type": types, "if-domain": [host]] as [String: Any], "action": ["type": "redirect", "redirect": ["transform": ["host": host]]] as [String: Any]]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules) else { return nil }

        return try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: host, encodedContentRuleList: String(decoding: data, as: UTF8.self))
    }

    // WebKit only follows a rule list's redirects when this private preference names the list.
    func allowRedirects(in preferences: WKWebpagePreferences) {
        guard preferences.responds(to: Self.activePatterns) else { return }

        preferences.perform(Self.activePatterns, with: [host: Set(["*://*/*"])] as NSDictionary)
    }

    // Rule lists do not redirect WebSockets.
    var webSocketScript: String {
        """
        if (location.hostname === '\(host)') window.WebSocket = class extends WebSocket {
          constructor(address, ...rest) {
            const url = new URL(address, location.href);
            if (['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)) url.hostname = '\(host)';
            super(url, ...rest);
          }
        };
        """
    }
}
