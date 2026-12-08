import Foundation

public enum AntigravityLive {
    public static func sessions(_ probe: LiveProbe) -> [LiveSession] {
        let now = Date.now
        return probe.tabs.compactMap { tab in
            guard !tab.sessionID.isEmpty else { return nil }

            let file = tab.transcript.flatMap(AntigravityTranscript.init)
            let status = if let file,
                            (0...300).contains(now.timeIntervalSince(file.modified)),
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
                waitingFor: nil,
                statusUpdatedAt: (file?.modified ?? tab.opened).timeIntervalSince1970 * 1000,
                startedAt: tab.opened.timeIntervalSince1970 * 1000,
                observesWaiting: false
            )
        }
    }
}
