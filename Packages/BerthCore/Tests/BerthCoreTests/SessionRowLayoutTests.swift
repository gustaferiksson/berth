@testable import BerthCore
import Foundation
import Testing

struct SessionRowLayoutTests {
    @Test func storedLayoutsWithoutAVersionGainTheSpacesTheOldRowsImplied() {
        let repositoryAbove = SessionRowLayout(json: #"{"above":["repository","age"],"title":["flag","contextRing","pullRequest"],"below":["branch"]}"#)
        #expect(repositoryAbove == SessionRowLayout(above: [.repository, .space, .age], title: [.status, .title, .space, .flag, .contextRing, .pullRequest], below: [.branch]))

        let standard = SessionRowLayout(json: #"{"above":[],"title":["flag","contextRing","pullRequest","repository","age"],"below":[]}"#)
        #expect(standard == .standard)
    }

    @Test func legacySecondaryLinesMigrateLikeStoredLayouts() {
        #expect(SessionRowLayout(legacySecondaryLine: "both") == SessionRowLayout(
            above: [.repository, .branch, .space, .age],
            title: [.status, .title, .space, .flag, .contextRing, .pullRequest],
            below: [.lastActivity]
        ))
    }

    @Test func currentLayoutsRoundTripAndKeepRepeatedSpaces() {
        let layout = SessionRowLayout(above: [.space, .repository, .space], title: [.title, .status], below: [])
        #expect(SessionRowLayout(json: layout.json) == layout)
    }

    @Test func titleAlwaysStaysOnTheTitleLine() {
        let decoded = SessionRowLayout(json: #"{"version":2,"above":["title","repository"],"title":["status"],"below":[]}"#)
        #expect(decoded == SessionRowLayout(above: [.repository], title: [.title, .status], below: []))
    }

    @Test func droppingMovesWithinALineAndBetweenLines() {
        var layout = SessionRowLayout(above: [.repository, .branch, .age], title: [.status, .title], below: [])
        layout.drop(SessionRowLayout.payload(.above, 0), to: .above, at: 3)
        #expect(layout.above == [.branch, .age, .repository])

        layout.drop("age", to: .below, at: 0)
        #expect(layout.above == [.branch, .repository])
        #expect(layout.below == [.age])
    }

    @Test func spacesAreCopiedFromThePaletteAndDeletedByDroppingThemBack() {
        var layout = SessionRowLayout(above: [], title: [.status, .title], below: [])
        layout.drop("space", to: .title, at: 2)
        layout.drop("space", to: .title, at: 2)
        #expect(layout.title == [.status, .title, .space, .space])
        #expect(layout.unplaced.contains(.space) == false)

        layout.drop(SessionRowLayout.payload(.title, 2), to: nil, at: 0)
        #expect(layout.title == [.status, .title, .space])
    }

    @Test func theTitleCannotBeMoved() {
        var layout = SessionRowLayout.standard
        let byName = layout.drop("title", to: .above, at: 0)
        let byPlace = layout.drop(SessionRowLayout.payload(.title, 1), to: .above, at: 0)
        #expect(!byName)
        #expect(!byPlace)
        #expect(layout == .standard)
    }
}
