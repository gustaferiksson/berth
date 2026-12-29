import Foundation

/// One step of a TCP connection to a dev server on another Mac, sent as a binary WebSocket message of kind, stream id and payload.
public enum TunnelFrame: Sendable, Equatable {
    public static let feature = "tunnel"

    case open(UInt32, port: UInt16)
    case opened(UInt32)
    case data(UInt32, Data)
    case credit(UInt32, UInt32)
    case end(UInt32)
    case close(UInt32)

    public var stream: UInt32 {
        switch self {
        case let .open(id, _), let .opened(id), let .data(id, _), let .credit(id, _), let .end(id), let .close(id): id
        }
    }

    public var encoded: Data {
        let (kind, payload): (UInt8, Data) = switch self {
        case let .open(_, port): (1, withUnsafeBytes(of: port.bigEndian) { Data($0) })
        case .opened: (2, Data())
        case let .data(_, bytes): (3, bytes)
        case let .credit(_, count): (4, withUnsafeBytes(of: count.bigEndian) { Data($0) })
        case .end: (5, Data())
        case .close: (6, Data())
        }
        return Data([kind]) + withUnsafeBytes(of: stream.bigEndian) { Data($0) } + payload
    }

    public init?(_ message: Data) {
        guard message.count >= 5, let kind = message.first else { return nil }

        let id = message.dropFirst().prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let payload = message.dropFirst(5)
        switch (kind, payload.count) {
        case (1, 2): self = .open(id, port: payload.reduce(0) { $0 << 8 | UInt16($1) })
        case (2, 0): self = .opened(id)
        case (3, 1...): self = .data(id, Data(payload))
        case (4, 4): self = .credit(id, payload.reduce(0) { $0 << 8 | UInt32($1) })
        case (5, 0): self = .end(id)
        case (6, 0): self = .close(id)
        default: return nil
        }
    }
}
