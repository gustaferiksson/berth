import Foundation

public enum AntigravityLive {
    public static func sessions(_ probe: LiveProbe) -> [LiveSession] {
        let now = Date.now
        return probe.tabs.compactMap { tab in
            guard !tab.sessionID.isEmpty else { return nil }

            let step: (index: Int, status: Int64)? = if tab.sessionID.utf8.count == 36, UUID(uuidString: tab.sessionID) != nil {
                AntigravityApproval.stepStatus(in: probe.directory.appending(path: "conversations/\(tab.sessionID).db"))
            } else {
                nil
            }
            let file = tab.transcript.flatMap(AntigravityTranscript.init)
            let waitingIndex = step?.status == 9 ? step?.index : nil
            let status = if waitingIndex != nil {
                "waiting"
            } else if step?.status == 6 {
                "idle"
            } else if let step, [1, 2, 8].contains(step.status), tab.interruptedAt.map({ (file?.modified ?? .distantPast) > $0 }) ?? true {
                "busy"
            } else if let file,
                      (0...300).contains(now.timeIntervalSince(file.modified)),
                      tab.interruptedAt.map({ file.modified > $0 }) ?? true,
                      !file.lastStepEndsTurn() {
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
                waitingFor: status == "waiting" ? PendingApproval.permissionPrompt : nil,
                statusUpdatedAt: (file?.modified ?? tab.opened).timeIntervalSince1970 * 1000 + Double(waitingIndex ?? 0),
                startedAt: tab.opened.timeIntervalSince1970 * 1000,
                observesWaiting: step != nil
            )
        }
    }
}
