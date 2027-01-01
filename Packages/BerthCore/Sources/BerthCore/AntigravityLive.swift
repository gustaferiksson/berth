import Foundation

public enum AntigravityLive {
    public static func sessions(_ probe: LiveProbe) -> [LiveSession] {
        let now = Date.now
        return probe.tabs.compactMap { tab in
            guard !tab.sessionID.isEmpty else { return nil }

            let database: URL? = tab.sessionID.utf8.count == 36 && UUID(uuidString: tab.sessionID) != nil ? probe.directory.appending(path: "conversations/\(tab.sessionID).db") : nil
            let step = database.flatMap(AntigravityApproval.stepStatus)
            let file = tab.transcript.flatMap(AntigravityTranscript.init)
            let waitingIndex = step?.status == 9 ? step?.index : nil
            let failure = database.flatMap(AntigravityErrors.turnEndingFailure)
            let status = if waitingIndex != nil {
                "waiting"
            } else if step?.status == 6 || failure != nil {
                "idle"
            } else if let step, [1, 2, 8].contains(step.status), tab.interruptedAt.map({ (file?.modified ?? .distantPast) > $0 }) ?? true {
                "busy"
            } else if let file,
                      (0...LiveProbe.busyWindow).contains(now.timeIntervalSince(file.modified)),
                      tab.interruptedAt.map({ file.modified > $0 }) ?? true,
                      file.lastStep()?.endsTurn != true {
                "busy"
            } else {
                "idle"
            }
            return LiveSession(
                pid: 0,
                sessionId: tab.sessionID,
                cwd: tab.cwd,
                kind: "tab",
                status: status,
                waitingFor: status == "waiting" ? WaitingReason.permissionPrompt : nil,
                statusUpdatedAt: (file?.modified ?? tab.opened).timeIntervalSince1970 * 1000 + Double(waitingIndex ?? 0),
                startedAt: tab.opened.timeIntervalSince1970 * 1000,
                observesWaiting: step != nil,
                turnError: status == "idle" ? failure?.message : nil,
                question: status == "idle" ? file?.lastStep().flatMap { $0.type == "PLANNER_RESPONSE" && $0.endsTurn ? $0.content.flatMap(SessionRecap.question) : nil } : nil
            )
        }
    }
}
