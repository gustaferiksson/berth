import CoreGraphics
import Foundation

public struct SimulatorError: Error, Equatable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }
}

public enum SimulatorScreen {
    /// Maps a point in the pane to device points: aspect-fit, centered, nil in the letterbox.
    public static func deviceTap(viewPoint: CGPoint, viewSize: CGSize, screenPoints: CGSize) -> CGPoint? {
        guard viewSize.width > 0, viewSize.height > 0, screenPoints.width > 0, screenPoints.height > 0 else { return nil }

        let scale = min(viewSize.width / screenPoints.width, viewSize.height / screenPoints.height)
        let drawn = CGSize(width: screenPoints.width * scale, height: screenPoints.height * scale)
        let origin = CGPoint(x: (viewSize.width - drawn.width) / 2, y: (viewSize.height - drawn.height) / 2)
        guard viewPoint.x >= origin.x, viewPoint.y >= origin.y, viewPoint.x <= origin.x + drawn.width, viewPoint.y <= origin.y + drawn.height else { return nil }

        let x = ((viewPoint.x - origin.x) / scale * 2).rounded() / 2
        let y = ((viewPoint.y - origin.y) / scale * 2).rounded() / 2
        return CGPoint(x: min(x, screenPoints.width), y: min(y, screenPoints.height))
    }
}

public enum SimulatorInput: Codable, Equatable, Sendable {
    case tap(x: Double, y: Double)
    case tapLabel(String)
    case tapID(String)
    case type(String)
    case swipe(startX: Double, startY: Double, endX: Double, endY: Double)
    case button(String)

    public static let buttons = ["home", "lock", "side-button", "siri"]
    public static let maxTextLength = 2000
    public static let coordinateRange = 0.0...5000.0

    public func validate() throws {
        switch self {
        case let .tap(x, y):
            try Self.check([x, y])

        case let .swipe(startX, startY, endX, endY):
            try Self.check([startX, startY, endX, endY])

        case let .tapLabel(text), let .tapID(text):
            guard !text.isEmpty, text.count <= 500 else { throw SimulatorError("Pass a label or id of 1 to 500 characters") }

        case let .button(name):
            guard Self.buttons.contains(name) else { throw SimulatorError("Button must be one of \(Self.buttons.joined(separator: ", "))") }

        case let .type(text):
            guard !text.isEmpty, text.count <= Self.maxTextLength else { throw SimulatorError("Text must be 1 to \(Self.maxTextLength) characters") }
            guard text.unicodeScalars.allSatisfy({ ($0.value >= 0x20 && $0.value < 0x7F) || $0 == "\n" }) else {
                throw SimulatorError("Text must be printable ASCII and newlines")
            }
        }
    }

    private static func check(_ coordinates: [Double]) throws {
        guard coordinates.allSatisfy({ $0.isFinite && coordinateRange.contains($0) }) else {
            throw SimulatorError("Coordinates must be numbers from 0 to 5000 device points")
        }
    }
}

public enum AXeCommand {
    public static func drivesSeveralScreens(version: String) -> Bool {
        (Int(version.trimmingPrefix("v").prefix(while: \.isNumber)) ?? 0) >= 2
    }

    /// Arguments for an already validated input; text travels on stdin so a leading dash is never an option.
    public static func arguments(for input: SimulatorInput, udid: String) -> (arguments: [String], stdin: Data?) {
        let number = { (value: Double) in String(format: "%g", value) }
        switch input {
        case let .tap(x, y): return (["tap", "-x", number(x), "-y", number(y), "--udid", udid], nil)

        case let .tapLabel(label): return (["tap", "--label", label, "--udid", udid], nil)

        case let .tapID(id): return (["tap", "--id", id, "--udid", udid], nil)

        case let .type(text): return (["type", "--stdin", "--udid", udid], Data(text.utf8))

        case let .swipe(startX, startY, endX, endY):
            return (["swipe", "--start-x", number(startX), "--start-y", number(startY), "--end-x", number(endX), "--end-y", number(endY), "--udid", udid], nil)

        case let .button(name): return (["button", name, "--udid", udid], nil)
        }
    }
}

public enum SimulatorOpenURL {
    public static func allows(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme.wholeMatch(of: /[a-z][a-z0-9+.-]*/) != nil else { return false }

        return !["file", "javascript", "data", "about"].contains(scheme)
    }
}

public enum SimulatorAppearance: String, Codable, Sendable {
    case light, dark
}

public struct SimulatorOwnership: Codable, Equatable, Sendable {
    private var created: Set<String> = []
    private var picked: Set<String> = []
    public private(set) var booted: [String] = []
    private var sessionDevices: [String: String] = [:]

    public init() {}

    public static func newDeviceName(session: String) -> String {
        "Berth " + session.prefix(8)
    }

    public func sessionDevice(for session: String) -> String? {
        sessionDevices[session]
    }

    public func session(owning udid: String) -> String? {
        sessionDevices.lazy.filter { $0.value == udid }.map(\.key).min()
    }

    public mutating func claim(udid: String, session: String, created isCreated: Bool) {
        sessionDevices[session] = udid
        if isCreated {
            created.insert(udid)
        } else {
            picked.insert(udid)
        }
    }

    public mutating func rekey(from old: String, to new: String) {
        guard let udid = sessionDevices.removeValue(forKey: old) else { return }

        sessionDevices[new] = udid
    }

    public func canAct(session _: String, udid: String) -> Bool {
        created.contains(udid) || picked.contains(udid)
    }

    public func canDelete(session: String, udid: String) -> Bool {
        created.contains(udid) && sessionDevices[session] == udid
    }

    public mutating func markBooted(_ udid: String) {
        guard !booted.contains(udid) else { return }

        booted.append(udid)
    }

    public mutating func markShutdown(_ udid: String) {
        booted.removeAll { $0 == udid }
    }

    public func devicesToShutDownOnQuit(devices: [SimulatorDevice]) -> [String] {
        devices.filter { $0.isBooted && booted.contains($0.udid) }.map(\.udid)
    }

    /// Matches an agent-supplied value against simctl's list; only a udid from that list is ever returned.
    public func resolve(nameOrUDID value: String, devices: [SimulatorDevice]) -> Result<String, SimulatorError> {
        if let device = devices.first(where: { $0.udid.caseInsensitiveCompare(value) == .orderedSame }) {
            return .success(device.udid)
        }

        let named = devices.filter { $0.name.caseInsensitiveCompare(value) == .orderedSame }
        if named.count == 1 { return .success(named[0].udid) }

        if named.count > 1 {
            let choices = named.map { "\($0.name) \($0.udid)" }.joined(separator: ", ")
            return .failure(SimulatorError("More than one simulator is named \(value), pass a udid: \(choices)"))
        }

        let owned = devices.filter { created.contains($0.udid) || picked.contains($0.udid) }
        guard !owned.isEmpty else {
            return .failure(SimulatorError("No simulator matches \(value), and Berth has none for you yet. Run berth sim boot to create one"))
        }

        let choices = owned.map { "\($0.name) \($0.udid)" }.joined(separator: ", ")
        return .failure(SimulatorError("No simulator matches \(value). Devices you can use: \(choices)"))
    }
}
