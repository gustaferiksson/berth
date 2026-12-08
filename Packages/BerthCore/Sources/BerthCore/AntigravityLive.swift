import Foundation

public enum AntigravityLive {
    public static func sessions(_ probe: LiveProbe) -> [LiveSession] {
        let now = Date.now
        return probe.tabs.compactMap { tab in
            guard !tab.sessionID.isEmpty else { return nil }

            let stepStatus: Int64? = if tab.sessionID.utf8.count == 36, UUID(uuidString: tab.sessionID) != nil {
                AntigravityApproval.stepStatus(in: probe.directory.appending(path: "conversations/\(tab.sessionID).db"))?.status
            } else {
                nil
            }
            let file = tab.transcript.flatMap(AntigravityTranscript.init)
            let status = if stepStatus == 9 {
                "waiting"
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
                statusUpdatedAt: (file?.modified ?? tab.opened).timeIntervalSince1970 * 1000,
                startedAt: tab.opened.timeIntervalSince1970 * 1000,
                observesWaiting: stepStatus != nil
            )
        }
    }
}
