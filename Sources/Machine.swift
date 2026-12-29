import BerthCore
import Foundation
import Security

struct Machine: Codable, Identifiable, Hashable {
    static let storageKey = "otherMacs"

    let id: UUID
    /// Part of every path on that Mac, so it stays as it was added.
    let name: String
    let url: URL
}

nonisolated enum MachineToken {
    private static func query(_ id: Machine.ID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "\(Bundle.main.bundleIdentifier ?? "dev.gustaf.berth").other-macs", kSecAttrAccount as String: id.uuidString]
    }

    static func read(_ id: Machine.ID) -> String? {
        var result: CFTypeRef?
        guard SecItemCopyMatching(query(id).merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }

        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ token: String, for id: Machine.ID) -> Bool {
        delete(id)
        return SecItemAdd(query(id).merging([kSecValueData as String: Data(token.utf8)]) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ id: Machine.ID) {
        SecItemDelete(query(id) as CFDictionary)
    }
}
