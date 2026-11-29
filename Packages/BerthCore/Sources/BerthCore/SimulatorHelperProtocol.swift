import CoreGraphics

public enum SimulatorHelperProtocol {
    public enum Edge: UInt32, Equatable, Sendable {
        case regular = 0
        case left = 1
        case top = 2
        case bottom = 3
        case right = 4
    }

    public enum Direction: String, Equatable, Sendable {
        case down, up
    }

    public enum Button: String, Equatable, Sendable {
        case home, lock, side, siri
    }

    public enum Command: Equatable, Sendable {
        case down(x: Double, y: Double, edge: Edge? = nil)
        case move(x: Double, y: Double)
        case up(x: Double, y: Double)
        case button(Button, Direction)
        case key(UInt16, Direction)
        case hid(page: UInt16, usage: UInt16, Direction)

        public init?(line: String) {
            guard let words = SimulatorHelperProtocol.words(in: line) else { return nil }

            switch words[0] {
            case "down", "move", "up":
                let isDown = words[0] == "down"
                guard words.count == 3 || (isDown && words.count == 4),
                      let x = SimulatorHelperProtocol.coordinate(words[1]),
                      let y = SimulatorHelperProtocol.coordinate(words[2]) else { return nil }

                if words.count == 4 {
                    guard words[3].utf8.count == 1,
                          let raw = UInt32(words[3]), let edge = Edge(rawValue: raw) else { return nil }

                    self = .down(x: x, y: y, edge: edge)
                } else if isDown {
                    self = .down(x: x, y: y)
                } else {
                    self = words[0] == "move" ? .move(x: x, y: y) : .up(x: x, y: y)
                }

            case "button":
                guard words.count == 3, let button = Button(rawValue: String(words[1])),
                      let direction = Direction(rawValue: String(words[2])) else { return nil }

                self = .button(button, direction)

            case "key":
                guard words.count == 3, let usage = Self.keyUsage(words[1]),
                      let direction = Direction(rawValue: String(words[2])) else { return nil }

                self = .key(usage, direction)

            case "hid":
                guard words.count == 4, let page = Self.keyUsage(words[1]), let usage = Self.keyUsage(words[2]),
                      let direction = Direction(rawValue: String(words[3])) else { return nil }

                self = .hid(page: page, usage: usage, direction)

            default:
                return nil
            }
        }

        public var line: String {
            switch self {
            case let .down(x, y, edge):
                if let edge { return "down \(x) \(y) \(edge.rawValue)" }
                return "down \(x) \(y)"

            case let .move(x, y): return "move \(x) \(y)"

            case let .up(x, y): return "up \(x) \(y)"

            case let .button(button, direction): return "button \(button.rawValue) \(direction.rawValue)"

            case let .key(usage, direction): return "key \(usage) \(direction.rawValue)"

            case let .hid(page, usage, direction): return "hid \(page) \(usage) \(direction.rawValue)"
            }
        }

        private static func keyUsage(_ token: Substring) -> UInt16? {
            let hexadecimal = token.hasPrefix("0x") || token.hasPrefix("0X")
            let digits = hexadecimal ? token.dropFirst(2) : token
            guard digits.first != "+", digits.first != "-" else { return nil }

            return UInt16(digits, radix: hexadecimal ? 16 : 10)
        }
    }

    public enum Notice: Equatable, Sendable {
        case ready(widthPoints: Double, heightPoints: Double, scale: Double)
        case frame
        case surface
        case error(String)

        public init?(line: String) {
            guard let words = SimulatorHelperProtocol.words(in: line) else { return nil }

            switch words[0] {
            case "ready":
                guard words.count == 4, let width = SimulatorHelperProtocol.coordinate(words[1]), width > 0,
                      let height = SimulatorHelperProtocol.coordinate(words[2]), height > 0,
                      let scale = Double(words[3]), scale.isFinite, scale > 0 else { return nil }

                self = .ready(widthPoints: width, heightPoints: height, scale: scale)

            case "frame" where words.count == 1: self = .frame

            case "surface" where words.count == 1: self = .surface

            case "error" where words.count > 1: self = .error(String(line.dropFirst(6)))

            default: return nil
            }
        }

        public var line: String {
            switch self {
            case let .ready(width, height, scale): return "ready \(width) \(height) \(scale)"

            case .frame: return "frame"

            case .surface: return "surface"

            case let .error(reason):
                let words = reason.split(whereSeparator: \.isWhitespace)
                return "error " + (words.isEmpty ? "unknown failure" : words.joined(separator: " "))
            }
        }
    }

    public static func coordinate(_ token: Substring) -> Double? {
        guard let value = Double(token), value.isFinite, SimulatorInput.coordinateRange.contains(value) else { return nil }

        return value
    }

    public static func touchDownEdge(explicit: Edge?, y: Double, heightPoints: Double, hasHomeIndicator: Bool) -> Edge {
        if let explicit { return explicit }

        return hasHomeIndicator && y >= heightPoints - 20 && y <= heightPoints ? .bottom : .regular
    }

    public static func nativeDescriptorIndex(surfaceSizes: [CGSize?], nativePixelSize: CGSize) -> Int? {
        guard nativePixelSize.width > 0, nativePixelSize.height > 0 else { return nil }

        return surfaceSizes.firstIndex(of: nativePixelSize)
    }

    private static func words(in line: String) -> [Substring]? {
        guard !line.isEmpty, !line.contains(where: { $0 != " " && $0.isWhitespace }) else { return nil }

        let words = line.split(separator: " ", omittingEmptySubsequences: false)
        return words.contains(where: \.isEmpty) ? nil : words
    }
}
