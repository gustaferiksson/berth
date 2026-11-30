import AppKit
import WebKit

struct BrowserExtensionGrants: Codable {
    static let storageKey = "browserExtensionGrants"

    let permissions: [String: Date]
    let matchPatterns: [String: Date]

    init(context: WKWebExtensionContext) {
        permissions = Dictionary(uniqueKeysWithValues: context.grantedPermissions.map { ($0.key.rawValue, $0.value) })
        matchPatterns = Dictionary(uniqueKeysWithValues: context.grantedPermissionMatchPatterns.map { ($0.key.string, $0.value) })
    }

    func apply(to context: WKWebExtensionContext) {
        context.grantedPermissions = Dictionary(uniqueKeysWithValues: permissions.map { (WKWebExtension.Permission(rawValue: $0.key), $0.value) })
        for (string, expiration) in matchPatterns where expiration > .now {
            if let pattern = try? WKWebExtension.MatchPattern(string: string) {
                context.setPermissionStatus(.grantedExplicitly, for: pattern, expirationDate: expiration)
            }
        }
    }
}

extension BrowserExtensions {
    func applyGrants(to context: WKWebExtensionContext) {
        if let saved = grants[context.uniqueIdentifier] {
            saved.apply(to: context)
            return
        }

        let permissions = context.webExtension.requestedPermissions
        let patterns = context.webExtension.allRequestedMatchPatterns.subtracting(context.webExtension.optionalPermissionMatchPatterns)
            .union(context.webExtension.requestedPermissionMatchPatterns)
        if grantsForSnapshot || approve(permissions.map(\.rawValue) + patterns.map(\.string), for: context) {
            for permission in permissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
            for pattern in patterns { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
        }
        if grantsForSnapshot {
            for permission in context.webExtension.optionalPermissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
            for pattern in context.webExtension.allRequestedMatchPatterns { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
        }
    }

    func saveGrants() {
        if persists { UserDefaults.standard.set(try? JSONEncoder().encode(grants), forKey: BrowserExtensionGrants.storageKey) }
    }

    func observeGrants(for context: WKWebExtensionContext, id: UUID) {
        guard persists else { return }

        recordGrants(context)
        let notifications = [
            WKWebExtensionContext.permissionsWereGrantedNotification,
            WKWebExtensionContext.grantedPermissionsWereRemovedNotification,
            WKWebExtensionContext.permissionMatchPatternsWereGrantedNotification,
            WKWebExtensionContext.grantedPermissionMatchPatternsWereRemovedNotification,
        ]
        grantObservers[id] = notifications.map { name in
            NotificationCenter.default.addObserver(forName: name, object: context, queue: .main) { [weak self, weak context] _ in
                MainActor.assumeIsolated {
                    if let context { self?.recordGrants(context) }
                }
            }
        }
    }

    private func recordGrants(_ context: WKWebExtensionContext) {
        grants[context.uniqueIdentifier] = BrowserExtensionGrants(context: context)
        saveGrants()
    }

    private func approve(_ descriptions: [String], for context: WKWebExtensionContext) -> Bool {
        if descriptions.isEmpty || grantsForSnapshot { return true }
        guard persists else { return false }

        let alert = NSAlert()
        alert.messageText = "Allow \(context.webExtension.displayName ?? "this extension") to use these permissions?"
        alert.informativeText = descriptions.sorted().joined(separator: "\n")
        alert.addButton(withTitle: "Allow")
        let deny = alert.addButton(withTitle: "Don’t Allow")
        deny.keyEquivalent = "\r"
        alert.buttons.first?.keyEquivalent = ""
        return alert.runModal() == .alertFirstButtonReturn
    }

    func webExtensionController(_: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>, in _: (any WKWebExtensionTab)?, for context: WKWebExtensionContext, completionHandler: @escaping (Set<WKWebExtension.Permission>, Date?) -> Void) {
        completionHandler(approve(permissions.map(\.rawValue), for: context) ? permissions : [], nil)
    }

    func webExtensionController(_: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>, in _: (any WKWebExtensionTab)?, for context: WKWebExtensionContext, completionHandler: @escaping (Set<URL>, Date?) -> Void) {
        completionHandler(approve(urls.map(\.absoluteString), for: context) ? urls : [], nil)
    }

    func webExtensionController(_: WKWebExtensionController, promptForPermissionMatchPatterns patterns: Set<WKWebExtension.MatchPattern>, in _: (any WKWebExtensionTab)?, for context: WKWebExtensionContext, completionHandler: @escaping (Set<WKWebExtension.MatchPattern>, Date?) -> Void) {
        completionHandler(approve(patterns.map(\.string), for: context) ? patterns : [], nil)
    }
}
