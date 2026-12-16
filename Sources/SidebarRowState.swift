import BerthCore
import Foundation
import Observation

@Observable
final class SidebarRowState {
    var isSelected: Bool
    var isUnread: Bool

    init(isSelected: Bool, isUnread: Bool) {
        self.isSelected = isSelected
        self.isUnread = isUnread
    }
}

extension Store {
    func hasUnseenActivity(_ session: SessionSummary) -> Bool {
        guard let seen = seenAt[session.id] else { return false }

        return (session.lastOutput ?? session.lastActivity) > seen
    }

    func isUnread(_ session: SessionSummary) -> Bool {
        guard !isDelegate(session.id), hasUnseenActivity(session) else { return false }

        let isViewed = isAppActive && tabs.contains { ($0.id == selectedTabID || separateWindows[$0.id] != nil) && $0.sessionID == session.id }
        return !isViewed && liveBySession[session.id]?.activity != .working
    }

    func rowState(of item: SidebarItem) -> SidebarRowState {
        if let state = sidebarRows[item] { return state }

        let isUnread = if case let .session(id) = item { unreadSessionIDs.contains(id) } else { false }
        let state = SidebarRowState(isSelected: selectedSidebarItems.contains(item), isUnread: isUnread)
        sidebarRows[item] = state
        return state
    }

    func syncSidebarRows() {
        let main = tabs.first { $0.id == mainTabID }
        let selected: Set<SidebarItem> = if !multiSelection.isEmpty {
            Set(multiSelection)
        } else if let sidebarCursor {
            [sidebarCursor]
        } else {
            Set([main.map { SidebarItem.tab($0.id) }, main?.sessionID.map(SidebarItem.session)].compactMap(\.self))
        }
        let unread = Set(sessionsByID.values.filter(isUnread).map(\.id))

        for item in selected.symmetricDifference(selectedSidebarItems) {
            sidebarRows[item]?.isSelected = selected.contains(item)
        }
        for id in unread.symmetricDifference(unreadSessionIDs) {
            sidebarRows[.session(id)]?.isUnread = unread.contains(id)
        }
        selectedSidebarItems = selected
        unreadSessionIDs = unread
    }
}
