import BerthCore
import Foundation

extension Store {
    func archive(_ sessionID: String) {
        archivedAt[sessionID] = .now
        snoozes[sessionID] = nil
        pinnedIDs.removeAll { $0 == sessionID }
        if multiSelection.contains(.session(sessionID)) { multiSelection.removeAll { $0 == .session(sessionID) } }
        applyGroups()
        if let tab = tab(forSession: sessionID) {
            close(tab.id)
        } else if let session = sessionsByID[sessionID] {
            machines.connection(for: session.cwd)?.send(.terminalClose(id: sessionID, endsTab: true))
        }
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

    func dismissQuestion(_ sessionID: String) {
        guard let question = liveBySession[sessionID]?.question else { return }

        dismissedQuestions[sessionID] = question
        refreshLive()
    }

    func flag(_ sessionID: String) {
        flaggedIDs.insert(sessionID)
    }

    func unflag(_ sessionID: String) {
        flaggedIDs.remove(sessionID)
    }

    func pin(_ sessionID: String) {
        guard !pinnedIDs.contains(sessionID) else { return }

        snoozes[sessionID] = nil
        pinnedIDs.append(sessionID)
        applyGroups()
    }

    func unpin(_ sessionID: String) {
        pinnedIDs.removeAll { $0 == sessionID }
        applyGroups()
    }

    func movePin(_ sessionID: String, onto target: String) {
        guard let index = pinnedIDs.firstIndex(of: target) else { return }

        pinnedIDs = SessionPins.moving(pinnedIDs, sessionID, onto: index)
        applyGroups()
    }

    func marks(of sessionID: String) -> SessionMarks {
        SessionMarks(archivedAt: archivedAt[sessionID], snooze: snoozes[sessionID], isPinned: pinnedIDs.contains(sessionID), isFlagged: flaggedIDs.contains(sessionID), seenAt: seenAt[sessionID], dismissedQuestion: dismissedQuestions[sessionID])
    }

    func setMarks(_ marks: [String: SessionMarks]) {
        let changed = marks.filter { self.marks(of: $0.key) != $0.value }
        guard !changed.isEmpty else { return }

        let flagged = flaggedIDs.subtracting(changed.keys).union(changed.filter(\.value.isFlagged).keys)
        if flagged != flaggedIDs { flaggedIDs = flagged }
        let pinned = pinnedIDs.filter { changed[$0]?.isPinned != false } + changed.filter { $0.value.isPinned && !pinnedIDs.contains($0.key) }.keys.sorted()
        if pinned != pinnedIDs { pinnedIDs = pinned }
        let seen = seenAt.filter { changed[$0.key] == nil }.merging(changed.compactMapValues(\.seenAt)) { $1 }
        if seen != seenAt { seenAt = seen }
        let snoozed = snoozes.filter { changed[$0.key] == nil }.merging(changed.compactMapValues(\.snooze)) { $1 }
        if snoozed != snoozes { snoozes = snoozed }
        let archived = archivedAt.filter { changed[$0.key] == nil }.merging(changed.compactMapValues(\.archivedAt)) { $1 }
        if archived != archivedAt { archivedAt = archived }
        applyGroups()
        let dismissed = dismissedQuestions.filter { changed[$0.key] == nil }.merging(changed.compactMapValues(\.dismissedQuestion)) { $1 }
        guard dismissed != dismissedQuestions else { return }

        dismissedQuestions = dismissed
        refreshLive()
    }
}
