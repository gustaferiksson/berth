@testable import BerthCore
import Foundation
import Testing

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [[String]] = []
    var all: [[String]] { lock.withLock { stored } }

    func record(_ arguments: [String]) {
        lock.withLock { stored.append(arguments) }
    }
}

private func fixturePage(kind: ItemPreview.Kind, state: ItemPreview.State = .open, author: String = "mara", viewer: String = "you", pendingReview: String? = nil) -> ItemPage {
    let preview = ItemPreview(kind: kind, repository: "acme/fieldnotes", number: 7, url: URL(string: "https://github.com/acme/fieldnotes/pull/7")!, title: "Keep the feed anchored", state: state, body: "Body", author: .init(login: author), createdAt: .now, updatedAt: .now, labels: [.init(name: "bug", color: "ff0000")])
    return ItemPage(preview: preview, viewer: viewer, timeline: [.init(id: 0, author: "jun", date: nil, kind: .comment(body: "Looks good"))], pendingReviewID: pendingReview)
}

private func handler(page: ItemPage?, calls: Calls, failure: String? = nil) -> RemoteItemHandler {
    RemoteItemHandler(
        repositories: { ["acme/fieldnotes", "not a repo", "--evil/x"] },
        list: { query, _ in
            ItemListPage(items: [ListedItem(kind: query.scope.kind, repository: "acme/fieldnotes", number: 7, url: URL(string: "https://github.com/acme/fieldnotes/pull/7")!, title: query.text, state: .open, author: "mara", createdAt: .now, updatedAt: .now, labels: [], commentCount: 2, reviewDecision: .approved, checks: .passed)], endCursor: "next", openCount: 3, closedCount: 1)
        },
        page: { _, _ in page },
        perform: { arguments in
            calls.record(arguments)
            return failure
        }
    )
}

private func roundTrip(_ message: RemoteClientMessage, through handler: RemoteItemHandler) async throws -> RemoteServerMessage {
    let request = try JSONDecoder().decode(RemoteClientMessage.self, from: JSONEncoder().encode(message))
    let response = try #require(await handler.respond(to: request))
    return try JSONDecoder().decode(RemoteServerMessage.self, from: JSONEncoder().encode(response))
}

struct RemoteItemHandlerTests {
    @Test func scopesListSavedQueriesThenValidRepositoriesOnly() async throws {
        let handler = handler(page: nil, calls: Calls())
        guard case let .itemScopes(scopes) = try await roundTrip(.itemScopes, through: handler) else {
            Issue.record("wrong reply")
            return
        }

        #expect(scopes.map(\.id).contains("pullRequest:review"))
        #expect(scopes.map(\.id).contains("issue:repo:acme/fieldnotes"))
        #expect(scopes.filter(\.isRepository).count == 2)
        #expect(!scopes.map(\.id).contains { $0.contains("evil") })
    }

    @Test func aListRequestReturnsOnePageAndAnUnknownScopeReturnsNone() async throws {
        let handler = handler(page: nil, calls: Calls())
        guard case let .itemList(_, state, _, _, page) = try await roundTrip(.itemList(scope: "pullRequest:mine", state: "open", text: "feed", after: nil), through: handler) else {
            Issue.record("wrong reply")
            return
        }

        #expect(state == "open")
        #expect(page?.items.first?.title == "feed")
        #expect(page?.endCursor == "next")
        guard case let .itemList(_, _, _, _, missing) = try await roundTrip(.itemList(scope: "pullRequest:repo:evil/repo", state: "open", text: "", after: nil), through: handler) else {
            Issue.record("wrong reply")
            return
        }

        #expect(missing == nil)
    }

    @Test func aPullRequestPageCarriesTheTimelineAndWhetherItCanBeReviewed() async throws {
        let handler = handler(page: fixturePage(kind: .pullRequest), calls: Calls())
        guard case let .itemPage(_, _, page) = try await roundTrip(.itemPage(repository: "acme/fieldnotes", number: 7), through: handler) else {
            Issue.record("wrong reply")
            return
        }

        #expect(page?.canReview == true)
        #expect(page?.timeline.first?.text == "Looks good")
        #expect(page?.labels == ["bug"])
    }

    @Test func commentsAndReviewsReachGhAsSeparateArgumentsAndTheReplyHoldsThePage() async throws {
        let calls = Calls()
        let handler = handler(page: fixturePage(kind: .pullRequest), calls: calls)
        guard case let .itemActionResult(_, _, error, page) = try await roundTrip(.itemAction(repository: "acme/fieldnotes", number: 7, action: .requestChanges("Please anchor it")), through: handler) else {
            Issue.record("wrong reply")
            return
        }

        #expect(error == nil)
        #expect(page != nil)
        #expect(calls.all == [["pr", "review", "7", "--repo", "acme/fieldnotes", "--request-changes", "--body=Please anchor it"]])
        _ = try await roundTrip(.itemAction(repository: "acme/fieldnotes", number: 7, action: .comment("  thanks  ")), through: handler)
        #expect(calls.all.last == ["pr", "comment", "7", "--repo", "acme/fieldnotes", "--body=thanks"])
    }

    @Test func refusesWhatThePhoneMustNotDo() async throws {
        let calls = Calls()
        let own = handler(page: fixturePage(kind: .pullRequest, author: "you"), calls: calls)
        let pullRequest = handler(page: fixturePage(kind: .pullRequest), calls: calls)
        let issue = handler(page: fixturePage(kind: .issue), calls: calls)
        for (target, action) in [(own, RemoteItemAction.approve("")), (pullRequest, .close), (pullRequest, .requestChanges("  ")), (pullRequest, .comment("")), (issue, .reopen), (issue, .approve(""))] {
            guard case let .itemActionResult(_, _, error, _) = try await roundTrip(.itemAction(repository: "acme/fieldnotes", number: 7, action: action), through: target) else {
                Issue.record("wrong reply")
                return
            }

            #expect(error != nil)
        }
        guard case let .itemActionResult(_, _, badError, _) = try await roundTrip(.itemAction(repository: "--repo=x/y", number: 7, action: .comment("hi")), through: pullRequest) else {
            Issue.record("wrong reply")
            return
        }

        #expect(badError != nil)
        #expect(calls.all.isEmpty)
    }

    @Test func closingAnIssueAndAGhFailureComeBackAsOutcomes() async throws {
        let calls = Calls()
        let issue = handler(page: fixturePage(kind: .issue), calls: calls)
        guard case let .itemActionResult(_, _, error, _) = try await roundTrip(.itemAction(repository: "acme/fieldnotes", number: 7, action: .close), through: issue) else {
            Issue.record("wrong reply")
            return
        }

        #expect(error == nil)
        #expect(calls.all == [["issue", "close", "7", "--repo", "acme/fieldnotes"]])
        let failing = handler(page: fixturePage(kind: .issue), calls: Calls(), failure: "HTTP 403")
        guard case let .itemActionResult(_, _, failure, _) = try await roundTrip(.itemAction(repository: "acme/fieldnotes", number: 7, action: .close), through: failing) else {
            Issue.record("wrong reply")
            return
        }

        #expect(failure == "HTTP 403")
    }

    @Test func sessionsCarryParentAndWaitingChildCountsThroughJSON() throws {
        let session = RemoteSession(id: "c", title: "Child", folder: "/tmp", branch: nil, lastActivity: .now, status: "idle", waitingFor: nil, waitingSince: nil, isOpen: true, isLocked: false, parentID: "p", waitingChildren: 2)
        let decoded = try JSONDecoder().decode(RemoteSession.self, from: JSONEncoder().encode(session))
        #expect(decoded.parentID == "p")
        #expect(decoded.waitingChildren == 2)
        let legacy = try JSONSerialization.data(withJSONObject: ["id": "x", "title": "t", "folder": "/", "lastActivity": 0, "isOpen": true, "isLocked": false])
        #expect(try JSONDecoder().decode(RemoteSession.self, from: legacy).parentID == nil)
    }
}
