import AppKit
import BerthCore
import Foundation

struct ReviewLocation: Equatable {
    var tabID: ReviewTab.ID
    var document: ReviewDocument
    var position: LanguageServerPosition?
}

extension ReviewModel {
    private static let stackedLines = 10
    private static let historyLimit = 100

    func recordTabSelection() {
        guard restoringLocation == nil, let tab = selectedTab else { return }

        let editor = editors[tab.document.path]
        record(ReviewLocation(tabID: tab.id, document: tab.document, position: editor.flatMap { $0.string.isEmpty ? nil : $0.position(ofOffset: $0.selectedRange().location) }))
    }

    func noteCaret(_ position: LanguageServerPosition, in tabID: ReviewTab.ID, document: ReviewDocument, isEdit: Bool) {
        let location = ReviewLocation(tabID: tabID, document: document, position: position)
        if let restoring = restoringLocation {
            guard restoring.document == document, restoring.position.map({ abs($0.line - position.line) < Self.stackedLines }) ?? true else { return }

            restoringLocation = nil
            locations[locationIndex] = location
            return
        }
        guard locations.indices.contains(locationIndex) else { return record(location) }

        let current = locations[locationIndex]
        let isNear = current.tabID == tabID && current.document == document && (current.position.map { isEdit || abs($0.line - position.line) < Self.stackedLines } ?? true)
        if isNear { locations[locationIndex] = location } else { record(location) }
    }

    func recordJump(to location: ReviewLocation) {
        guard restoringLocation == nil else { return }

        record(location)
    }

    func go(by offset: Int) {
        var target = locationIndex + offset
        while locations.indices.contains(target) {
            if restore(locations[target]) {
                locationIndex = target
                updateAvailability()
                locations[target].tabID = selectedTabID ?? locations[target].tabID
                focusesEditor = true
                return
            }
            target += offset
        }
    }

    private func record(_ location: ReviewLocation) {
        if locations.indices.contains(locationIndex) {
            let current = locations[locationIndex]
            if current.tabID == location.tabID, current.document == location.document, current.position == nil || location.position == nil || current.position?.line == location.position?.line {
                locations[locationIndex].position = location.position ?? current.position
                return
            }
        }
        locations = Array((locations.prefix(locationIndex + 1) + [location]).suffix(Self.historyLimit))
        locationIndex = locations.count - 1
        updateAvailability()
    }

    private func updateAvailability() {
        if canGoBack != (locationIndex > 0) { canGoBack = locationIndex > 0 }
        if canGoForward != (locationIndex + 1 < locations.count) { canGoForward = locationIndex + 1 < locations.count }
    }

    private func restore(_ entry: ReviewLocation) -> Bool {
        restoringLocation = entry
        if let tab = tabs.first(where: { $0.id == entry.tabID && $0.document == entry.document }) {
            selectedTabID = tab.id
        } else if let document = existing(entry.document) {
            open(document)
        } else {
            restoringLocation = nil
            return false
        }
        reveal = entry.position.map { (entry.document, LanguageServerRange(start: $0, end: $0)) }
        Task {
            try? await Task.sleep(for: .seconds(1))
            if restoringLocation == entry { restoringLocation = nil }
        }
        return true
    }
}
