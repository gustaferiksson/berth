import BerthCore
import Foundation

extension Store {
    func markCompacting(tab id: UUID) {
        guard let sessionID = tabs.first(where: { $0.id == id })?.sessionID, let transcript = index.url(ofSession: sessionID) else { return }

        compactions.started(session: sessionID, transcript: transcript)
        refreshLive()
    }
}
