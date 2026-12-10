@testable import BerthCore
import Foundation
import Testing

struct ItemListTests {
    private func list(_ nodes: String, hasNext: Bool = false) -> Data {
        Data(#"{"data":{"list":{"pageInfo":{"hasNextPage":\#(hasNext),"endCursor":"c1"},"nodes":[\#(nodes)]},"open":{"issueCount":4},"closed":{"issueCount":9}}}"#.utf8)
    }

    @Test func pullRequestsDecodeStateChecksAndSkipHolesInTheSearch() throws {
        let merged = #"{"number":5,"title":"Merged","url":"https://github.com/acme/web/pull/5","state":"MERGED","merged":true,"isDraft":false,"createdAt":"2026-12-01T10:00:00Z","updatedAt":"2026-12-02T10:00:00Z","author":{"login":"mara"},"repository":{"nameWithOwner":"acme/web"},"labels":{"nodes":[{"name":"bug","color":"d73a4a"}]},"comments":{"totalCount":3},"reviewDecision":"APPROVED","statusCheckRollup":{"state":"SUCCESS"}}"#
        let draft = #"{"number":6,"title":"Draft","url":"https://github.com/acme/web/pull/6","state":"OPEN","isDraft":true,"createdAt":"2026-12-01T10:00:00Z","updatedAt":"2026-12-02T10:00:00Z","author":null,"repository":{"nameWithOwner":"acme/web"},"labels":{"nodes":[]},"comments":{"totalCount":0},"reviewDecision":null,"statusCheckRollup":null}"#
        let page = try #require(ItemList.parse(list("\(merged),{},null,\(draft)", hasNext: true), kind: .pullRequest))
        #expect(page.items.map(\.state) == [.merged, .draft])
        #expect(page.items[0].checks == .passed)
        #expect(page.items[0].reviewDecision == .approved)
        #expect(page.items[0].labels == [ListedItem.Label(name: "bug", color: "d73a4a")])
        #expect(page.items[1].author == nil)
        #expect(page.endCursor == "c1")
        #expect(page.openCount == 4)
        #expect(page.closedCount == 9)
    }

    @Test func issuesDecodeTheirCloseReasonAndALastPageHasNoCursor() throws {
        let node = { (state: String, reason: String) in #"{"number":9,"title":"T","url":"https://github.com/acme/api/issues/9","state":"\#(state)","stateReason":"\#(reason)","createdAt":"2026-12-01T10:00:00Z","updatedAt":"2026-12-02T10:00:00Z","author":{"login":"x"},"repository":{"nameWithOwner":"acme/api"},"labels":{"nodes":[]},"comments":{"totalCount":1}}"# }
        let page = try #require(ItemList.parse(list("\(node("CLOSED", "NOT_PLANNED")),\(node("OPEN", "REOPENED"))"), kind: .issue))
        #expect(page.items.map(\.state) == [.notPlanned, .open])
        #expect(!page.hasMore)
    }

    @Test func graphQLErrorsOrMissingCountsFailTheWholePage() {
        #expect(ItemList.parse(Data(#"{"data":{"list":{"nodes":[]}},"errors":[{"message":"x"}]}"#.utf8), kind: .issue) == nil)
        #expect(ItemList.parse(Data(#"{"data":{"list":{"nodes":[]}}}"#.utf8), kind: .issue) == nil)
    }

    @Test func filtersAndSortBecomeSearchQualifiers() {
        var query = ItemListQuery(scope: ItemListScope(kind: .pullRequest, filter: .repository("acme/web")))
        query.author = "mara"
        query.label = "needs \"work\""
        query.text = " retry "
        query.sort = .recentlyUpdated
        let arguments = ItemList.arguments(for: query, after: "abc")
        #expect(arguments.contains("list=is:pr archived:false repo:acme/web is:open author:mara label:\"needs work\" retry sort:updated-desc"))
        #expect(arguments.contains("closed=is:pr archived:false repo:acme/web is:closed author:mara label:\"needs work\" retry sort:updated-desc"))
        #expect(arguments.contains("after=abc"))
    }

    @Test func sidebarCountsDecodeOneAliasPairPerScope() throws {
        let scopes = ItemListScope.issues
        let json = #"{"data":{"a0open":{"issueCount":2},"a0closed":{"issueCount":5},"a1open":{"issueCount":0},"a1closed":{"issueCount":1},"a2open":{"issueCount":3},"a2closed":{"issueCount":3}}}"#
        let counts = try #require(ItemList.parseCounts(Data(json.utf8), scopes: scopes))
        #expect(counts[scopes[0]] == ItemListCounts(open: 2, closed: 5))
        #expect(counts[scopes[2]] == ItemListCounts(open: 3, closed: 3))
    }

    @Test func nextPageAppendsWithoutDuplicates() throws {
        let node = #"{"number":1,"title":"T","url":"https://github.com/acme/api/issues/1","state":"OPEN","createdAt":"2026-12-01T10:00:00Z","updatedAt":"2026-12-02T10:00:00Z","repository":{"nameWithOwner":"acme/api"}}"#
        let page = try #require(ItemList.parse(list(node, hasNext: true), kind: .issue))
        let merged = page.appending(page)
        #expect(merged.items.count == 1)
    }

    @Test func cacheRoundTripsAndExpires() throws {
        var cache = ItemListCache()
        let page = ItemListPage(items: [], endCursor: nil, openCount: 1, closedCount: 2)
        let now = Date(timeIntervalSince1970: 1_000_000)
        cache.pages["k"] = ItemListCache.Entry(page: page, fetchedAt: now)
        cache.counts[ItemListScope.issues[0]] = ItemListCounts(open: 1, closed: 2)
        let url = FileManager.default.temporaryDirectory.appending(path: "berth-\(UUID().uuidString)/items.json")
        cache.save(to: url)
        #expect(ItemListCache.load(from: url) == cache)
        #expect(try ItemListCache.isFresh(#require(cache.pages["k"]), now: now + 60))
        #expect(try !ItemListCache.isFresh(#require(cache.pages["k"]), now: now + 600))
        cache.prune(now: now + 8 * 24 * 3600)
        #expect(cache.pages.isEmpty)
    }
}
