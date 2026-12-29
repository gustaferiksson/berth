import Foundation

/// What one Mac's Berth asks another's.
public enum MacClientMessage: Codable, Sendable {
    case library
    case marks(sessionID: String, marks: SessionMarks)
    case terminalStart(RemoteTerminalStart)
    case terminalOpen(id: String, cols: UInt16, rows: UInt16)
    case terminalInput(id: String, data: Data)
    case terminalResize(id: String, cols: UInt16, rows: UInt16)
    case terminalClose(id: String, endsTab: Bool)
    case request(id: String, chunk: Data, isLast: Bool)
    case watch(id: String, paths: [String], latency: TimeInterval)
    case unwatch(id: String)
}

public enum MacServerMessage: Codable, Sendable {
    case library(RemoteLibrary)
    case terminalOutput(id: String, data: Data)
    case terminalEnded(id: String, reason: String?)
    case reply(id: String, chunk: Data, isLast: Bool, failure: ReviewGitError?)
    case changed(id: String, paths: [String])
}
