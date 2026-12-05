import Foundation

public nonisolated enum RemotePairing {
    public static let scheme = "berthremote"

    public nonisolated enum Failure: Error, Equatable, CustomStringConvertible {
        case unparseableAddress
        case notSecureWebSocket(scheme: String?)
        case noHost
        case invalidToken(length: Int, hasDisallowedCharacters: Bool)

        public var description: String {
            switch self {
            case .unparseableAddress:
                "The address is not a valid URL."
            case let .notSecureWebSocket(scheme):
                "The address must start with wss://, it starts with \(scheme.map { $0 + "://" } ?? "no scheme")."
            case .noHost:
                "The address has no host name."
            case let .invalidToken(length, hasDisallowedCharacters):
                "The token is \(length) characters\(hasDisallowedCharacters ? " and contains characters that are not allowed" : ""), it must be \(tokenLengths.lowerBound) to \(tokenLengths.upperBound) base64 characters."
            }
        }
    }

    private static let tokenLengths = 16...128
    private static let tokenBytes = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=_-".utf8)
    private static let queryAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    public static func payload(address: String, token: String) -> Result<String, Failure> {
        guard let url = URL(string: address) else { return .failure(.unparseableAddress) }
        guard url.scheme == "wss" else { return .failure(.notSecureWebSocket(scheme: url.scheme)) }
        guard url.host()?.isEmpty == false else { return .failure(.noHost) }

        if let failure = tokenFailure(token) { return .failure(failure) }

        let encodedAddress = url.absoluteString.addingPercentEncoding(withAllowedCharacters: queryAllowed) ?? ""
        let encodedToken = token.addingPercentEncoding(withAllowedCharacters: queryAllowed) ?? ""
        return .success("\(scheme)://pair?url=\(encodedAddress)&token=\(encodedToken)")
    }

    public static func parse(_ payload: String) -> (url: URL, token: String)? {
        guard payload.utf8.count <= 1024,
              let components = URLComponents(string: payload),
              components.scheme == scheme,
              components.host == "pair",
              let items = components.queryItems,
              items.count == 2,
              let address = items.first(where: { $0.name == "url" })?.value,
              let token = items.first(where: { $0.name == "token" })?.value,
              tokenFailure(token) == nil,
              let url = URL(string: address),
              url.scheme == "wss",
              url.host()?.isEmpty == false,
              url.user == nil,
              url.password == nil
        else { return nil }

        return (url, token)
    }

    // A plain loop: Xcode 27.1's release build compiled allSatisfy over a CharacterSet.contains reference to always reject.
    private static func tokenFailure(_ token: String) -> Failure? {
        var hasDisallowedCharacters = false
        for byte in token.utf8 where !tokenBytes.contains(byte) {
            hasDisallowedCharacters = true
            break
        }
        let length = token.utf8.count
        guard tokenLengths.contains(length), !hasDisallowedCharacters else {
            return .invalidToken(length: length, hasDisallowedCharacters: hasDisallowedCharacters)
        }

        return nil
    }
}
