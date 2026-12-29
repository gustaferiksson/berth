import BerthCore
import Foundation

extension Store {
    func archive(_ sessionID: String) {
        archivedAt[sessionID] = .now
        snoozes[sessionID] = nil
        pinnedIDs.removeAll { $0 == sessionID }
        if multiSelection.contains(.session(sessionID)) { multiSelection.removeAll { $0 == .session(sessionID) } }
        applyGroups()
        if let tab = tab(forSession: sessionID) { close(tab.id) }
        browser.discard(sessionID)
    }

    func archiveKeepingTab(_ sessionID: String) {
        archivedAt[sessionID] = .now
        applyGroups()
    }

    func unarchive(_ sessionID: String) {
        archivedAt[sessionID] = nil
        applyGroups()
    }

    func snooze(_ sessionID: String, _ snooze: SessionSnooze) {
        snoozes[sessionID] = snooze
        pinnedIDs.removeAll { $0 == sessionID }
        multiSelection.removeAll { $0 == .session(sessionID) }
        applyGroups()
    }

    func unsnooze(_ sessionID: String) {
        snoozes[sessionID] = nil
        applyGroups()
    }

    func snooze(of sessionID: String) -> SessionSnooze? {
        snoozes[sessionID]
    }

    func markRead(_ sessionID: String) {
        seenAt[sessionID] = .now
    }

    func markUnread(_ sessionID: String) {
        seenAt[sessionID] = .distantPast
    }

    func flag(_ sessionID: String) {
        flaggedIDs.insert(sessionID)
    }

    func unflag(_ sessionID: String) {
        flaggedIDs.remove(sessionID)
    }

    func pin(_ sessionID: String) {
        guard !pinnedIDs.contains(sessionID) else { return }

        pinnedIDs.append(sessionID)
        applyGroups()
    }

    func unpin(_ sessionID: String) {
        pinnedIDs.removeAll { $0 == sessionID }
        applyGroups()
    }

    func movePin(_ sessionID: String, onto index: Int) {
        pinnedIDs = SessionPins.moving(pinnedIDs, sessionID, onto: index)
        applyGroups()
    }

    func marks(of sessionID: String) -> SessionMarks {
        SessionMarks(archivedAt: archivedAt[sessionID], snooze: snoozes[sessionID], isPinned: pinnedIDs.contains(sessionID), isFlagged: flaggedIDs.contains(sessionID), seenAt: seenAt[sessionID])
    }

    func setMarks(_ marks: SessionMarks, of sessionID: String) {
        let current = self.marks(of: sessionID)
        guard marks != current else { return }

        if marks.isFlagged != current.isFlagged { if marks.isFlagged { flag(sessionID) } else { unflag(sessionID) } }
        if marks.seenAt != current.seenAt { seenAt[sessionID] = marks.seenAt }
        if marks.isPinned != current.isPinned { if marks.isPinned { pinnedIDs.append(sessionID) } else { pinnedIDs.removeAll { $0 == sessionID } } }
        if marks.snooze != current.snooze { snoozes[sessionID] = marks.snooze }
        if marks.archivedAt != current.archivedAt { archivedAt[sessionID] = marks.archivedAt }
        applyGroups()
    }
}
