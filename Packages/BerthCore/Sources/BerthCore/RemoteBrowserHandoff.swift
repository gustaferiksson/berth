import Darwin
import Foundation

public nonisolated enum RemoteBrowserHandoff {
    public struct Outcome: Equatable, Sendable {
        public let accepted: [RemoteCookie]
        public let refused: Int
    }

    public static let maxCookies = 150
    public static let maxHosts = 20
    public static let maxNameBytes = 256
    public static let maxValueBytes = 4096
    public static let maxTotalBytes = 128 * 1024

    private static let localSuffixes = [".localhost", ".local", ".internal", ".lan", ".home.arpa"]

    public static func isPhoneReachable(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.user == nil,
              let host = url.host(percentEncoded: false)?.lowercased() else { return false }

        return isPublicName(host) || isPublicIPv4(host)
    }

    public static func accepted(_ cookies: [RemoteCookie], visitedHosts: [String], now: Date = .now) -> Outcome {
        let hosts = visitedHosts.map { $0.lowercased() }.filter(isPublicName).prefix(maxHosts)
        let size = cookies.reduce(0) { $0 + $1.name.utf8.count + $1.value.utf8.count + $1.domain.utf8.count + $1.path.utf8.count }
        guard cookies.count <= maxCookies, size <= maxTotalBytes else { return Outcome(accepted: [], refused: cookies.count) }

        let kept = cookies.filter { isValid($0, hosts: Array(hosts), now: now) }
        return Outcome(accepted: kept, refused: cookies.count - kept.count)
    }

    private static func isValid(_ cookie: RemoteCookie, hosts: [String], now: Date) -> Bool {
        let domain = cookie.domain.lowercased().drop { $0 == "." }.description
        guard isPublicName(domain), hosts.contains(where: { $0 == domain || $0.hasSuffix("." + domain) }) else { return false }

        guard !cookie.name.isEmpty, cookie.name.utf8.count <= maxNameBytes, cookie.value.utf8.count <= maxValueBytes else { return false }

        guard cookie.name.allSatisfy(isTokenCharacter), cookie.value.allSatisfy({ isCookieValueCharacter($0) }) else { return false }

        guard cookie.path.hasPrefix("/"), cookie.path.utf8.count <= 1024, cookie.path.allSatisfy(isCookieValueCharacter) else { return false }

        return cookie.expires.map { Date(timeIntervalSince1970: $0) > now } ?? true
    }

    private static func isTokenCharacter(_ character: Character) -> Bool {
        isCookieValueCharacter(character) && !" =,\"\\".contains(character)
    }

    private static func isCookieValueCharacter(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { $0.value > 0x20 && $0.value != 0x7F && $0 != ";" } || character == " "
    }

    private static func isPublicName(_ host: String) -> Bool {
        let name = host.hasSuffix(".") ? String(host.dropLast()) : host
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, name != "localhost", !localSuffixes.contains(where: name.hasSuffix) else { return false }

        guard labels.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } }) else { return false }

        return !labels.allSatisfy { $0.allSatisfy(\.isNumber) }
    }

    private static func isPublicIPv4(_ host: String) -> Bool {
        var address = in_addr()
        guard inet_pton(AF_INET, host, &address) == 1 else { return false }

        let octets = withUnsafeBytes(of: address.s_addr) { Array($0) }
        switch (octets[0], octets[1]) {
        case (0, _), (10, _), (127, _), (169, 254), (192, 168): return false
        case (172, 16 ... 31), (100, 64 ... 127): return false
        case (224 ... 255, _): return false
        default: return true
        }
    }
}
