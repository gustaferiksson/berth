import CoreGraphics
import Foundation

public struct RemoteSimulatorState: Codable, Sendable, Equatable {
    public static let feature = "simulator"

    public let hasSimctl: Bool
    public let axePath: String?
    public let devices: [SimulatorDevice]
    public let ownership: SimulatorOwnership
    public let transitions: [String: String]
    public let displays: [String: SimulatorDisplay]
    public let capRefusal: SimulatorCap.Refusal?

    public init(hasSimctl: Bool, axePath: String?, devices: [SimulatorDevice], ownership: SimulatorOwnership, transitions: [String: String], displays: [String: SimulatorDisplay], capRefusal: SimulatorCap.Refusal?) {
        self.hasSimctl = hasSimctl
        self.axePath = axePath
        self.devices = devices
        self.ownership = ownership
        self.transitions = transitions
        self.displays = displays
        self.capRefusal = capRefusal
    }
}

public enum RemoteSimulatorAction: Codable, Sendable, Equatable {
    case refresh
    case create(session: String)
    case boot(udid: String?, session: String)
    case shutDown(udid: String)
    case delete(udid: String, session: String)
    case pick(udid: String, session: String)
    case hinge(udid: String, hinge: SimulatorHinge)
    case toggleAppearance(udid: String)
    case axe(udid: String, arguments: [String])
    case screenshot(udid: String)
    case chrome(deviceTypeID: String)
    case dismissCapRefusal

    public var udid: String? {
        switch self {
        case let .boot(udid, _): udid
        case let .shutDown(udid), let .delete(udid, _), let .pick(udid, _), let .hinge(udid, _), let .toggleAppearance(udid), let .axe(udid, _), let .screenshot(udid): udid
        case .refresh, .create, .chrome, .dismissCapRefusal: nil
        }
    }

    public var session: String? {
        switch self {
        case let .create(session), let .boot(_, session), let .delete(_, session), let .pick(_, session): session
        default: nil
        }
    }
}

public struct RemoteSimulatorResult: Codable, Sendable, Equatable {
    public static let screenshotFile = "screen.png"

    public let output: String
    public let error: String?
    public let files: [String: Data]

    public var outcome: Result<String, SimulatorError> { error.map { .failure(SimulatorError($0)) } ?? .success(output) }

    public init(output: String = "", error: String? = nil, files: [String: Data] = [:]) {
        self.output = output
        self.error = error
        self.files = files
    }

    public init(_ outcome: Result<String, SimulatorError>) {
        switch outcome {
        case let .success(output): self.init(output: output)
        case let .failure(error): self.init(error: error.message)
        }
    }
}
