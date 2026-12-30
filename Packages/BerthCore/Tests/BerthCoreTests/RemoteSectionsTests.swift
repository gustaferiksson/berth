import BerthCore
import Foundation
import Testing

struct RemoteSectionsTests {
    @Test func sectionWithDisplayFieldsRoundTrips() throws {
        let session = RemoteSession(id: "demo", title: "Sort the seeds", folder: "/garden", branch: nil, lastActivity: Date(timeIntervalSinceReferenceDate: 0), status: nil, waitingFor: nil, waitingSince: nil, isOpen: false, isLocked: false, isPinned: true)
        let group = RemoteGroup(id: "recent:older", title: "Older", sessions: [session], isCollapsed: true, visibleCount: 0)

        let encoded = try JSONEncoder().encode([group])
        let decoded = try JSONDecoder().decode([RemoteGroup].self, from: encoded)

        #expect(decoded == [group])
    }

    @Test func updatesRebuildTheListTheyWereMadeFrom() throws {
        func session(_ id: String, line: String? = nil) -> RemoteSession {
            RemoteSession(id: id, title: "Water bed \(id)", folder: "/garden", branch: nil, lastActivity: Date(timeIntervalSinceReferenceDate: 0.1), status: nil, waitingFor: nil, waitingSince: nil, isOpen: false, isLocked: false, line: line)
        }
        let lists = [
            [RemoteGroup(id: "active", title: "Active", sessions: [session("a"), session("b")]), RemoteGroup(id: "garden", title: "Garden", sessions: [session("c"), session("d")], visibleCount: 1)],
            [RemoteGroup(id: "active", title: "Active", sessions: [session("a", line: "Digging"), session("b")]), RemoteGroup(id: "garden", title: "Garden", sessions: [session("c"), session("d")], visibleCount: 1)],
            [RemoteGroup(id: "active", title: "Active", sessions: [session("b"), session("a")]), RemoteGroup(id: "garden", title: "Garden", sessions: [session("d")]), RemoteGroup(id: "archived", title: "Done", sessions: [session("c")], isCollapsed: true)],
            [RemoteGroup(id: "archived", title: "Done", sessions: [session("c"), session("e")], isCollapsed: true), RemoteGroup(id: "active", title: "Working", sessions: [session("a")])],
            [],
            [RemoteGroup(id: "active", title: "Active", sessions: [session("a")])],
        ]

        var shown = lists[0]
        for (old, new) in zip(lists, lists.dropFirst()) {
            let update = try JSONDecoder().decode(RemoteSessionUpdate.self, from: JSONEncoder().encode(RemoteSessionUpdate(from: old, to: new)))
            shown = update.applied(to: shown)
            #expect(shown == new)
        }
        let line = try String(decoding: JSONEncoder().encode(RemoteSessionUpdate(from: lists[0], to: lists[1])), as: UTF8.self)
        #expect(line.contains("Digging"))
        #expect(!line.contains("Water bed b"))
        #expect(!line.contains("sessionIDs"))
    }

    @Test func legacySectionDecodesWithoutDisplayFields() throws {
        let json = Data("""
        {
          "id": "pinned",
          "title": "Pinned",
          "sessions": [
            {"id":"demo","title":"Sort the seeds","folder":"/garden","lastActivity":0,"isOpen":false,"isLocked":false}
          ]
        }
        """.utf8)
        let group = try JSONDecoder().decode(RemoteGroup.self, from: json)
        let session = try #require(group.sessions.first)

        #expect(group.isCollapsed == nil)
        #expect(group.visibleCount == nil)
        #expect(session.isPinned == nil)
    }
}
