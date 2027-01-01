import Foundation

public struct LiveActivityTokens: Codable, Equatable, Sendable {
    public static let claimLifetime: TimeInterval = 90

    public var start: PushDevice?
    public var update: PushDevice?
    public var changedAt = Date.distantPast

    public init() {}
}

/// What one Mac's Berth asks another's.
public enum MacClientMessage: Codable, Sendable {
    case library
    case marks(sessionID: String, marks: SessionMarks)
    case terminalStart(RemoteTerminalStart)
    case terminalOpen(id: String, cols: UInt16, rows: UInt16)
    case terminalInput(id: String, data: Data)
    case terminalResize(id: String, cols: UInt16, rows: UInt16)
    case terminalClose(id: String, endsTab: Bool)
    case simulatorWatch
    case simulatorAction(id: UUID, action: RemoteSimulatorAction)
    case simulatorOpen(stream: UInt32, udid: String)
    case simulatorShown(stream: UInt32, sequence: UInt32)
    case simulatorInput(stream: UInt32, line: String)
    case simulatorClose(stream: UInt32)
    case session(id: UUID, sessionID: String, call: SessionCall)
    case watchTranscripts(Bool)
    case watchProgress
    case request(id: UUID, chunk: Data, isLast: Bool)
    case watch(id: UUID, paths: [String], latency: TimeInterval)
    case unwatch(id: UUID)
    /// The sender writes the Lock Screen activity, until `LiveActivityTokens.claimLifetime` after its last claim.
    case liveActivityClaim(LiveActivityTokens)
}

public enum MacServerMessage: Codable, Sendable {
    case library(RemoteLibrary)
    case terminalOutput(id: String, data: Data)
    case terminalEnded(id: String, reason: String?)
    case simulatorState(RemoteSimulatorState)
    case simulatorResult(id: UUID, result: RemoteSimulatorResult)
    case simulatorReady(stream: UInt32, width: Double, height: Double, scale: Double)
    case simulatorEnded(stream: UInt32, reason: String)
    case answer(id: UUID, value: Data?)
    case transcriptsChanged(paths: [String])
    case progress(SessionProgress)
    /// Comes before the answer. A nil answer after a part means the part is a `ReviewGitError`.
    case part(id: UUID, data: Data)
    case changed(id: UUID, paths: [String])
    /// Answers a claim whose tokens are older.
    case liveActivityTokens(LiveActivityTokens)
}
