import BerthCore
import Foundation
import Observation

struct ItemRow: Identifiable, Equatable {
    let item: ListedItem
    let sessionIDs: [String]

    var id: String { item.id }
}

@MainActor
@Observable
final class ItemListsModel {
    enum Phase {
        case idle, loading, loaded, failed
    }

    private static let repositoryLimit = 12

    private(set) var query = ItemListQuery(scope: ItemListScope.pullRequests[0])
    private(set) var page: ItemListPage?
    private(set) var rows: [ItemRow] = []
    private(set) var phase = Phase.idle
    private(set) var isLoadingMore = false
    private(set) var counts: [ItemListScope: ItemListCounts] = [:]
    private(set) var authors: [String] = []
    private(set) var labels: [String] = []
    var cursorID: String?
    var opened: ItemReference?

    @ObservationIgnored private var cache: ItemListCache
    @ObservationIgnored private var lastScopes: [ItemKind: ItemListScope] = [:]
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var countsLoading: Task<Void, Never>?
    @ObservationIgnored private var countsFetchedAt = Date.distantPast
    @ObservationIgnored private var sessionIDs: [String: [String]] = [:]
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private let file: URL?

    init(file: URL?) {
        self.file = file
        cache = file.map(ItemListCache.load(from:)) ?? ItemListCache()
        counts = cache.counts
    }

    func scope(of kind: ItemKind) -> ItemListScope {
        lastScopes[kind] ?? ItemListScope.saved(kind)[0]
    }

    func activate(_ kind: ItemKind) {
        guard query.scope.kind != kind || phase == .idle else { return load() }

        show(scope(of: kind))
    }

    func show(_ scope: ItemListScope) {
        lastScopes[scope.kind] = scope
        query = ItemListQuery(scope: scope)
        cursorID = nil
        load()
    }

    func update(_ change: (inout ItemListQuery) -> Void) {
        var next = query
        change(&next)
        guard next != query else { return }

        query = next
        load()
    }

    func refresh() {
        load(force: true)
    }

    func link(_ sessionIDs: [String: [String]]) {
        guard sessionIDs != self.sessionIDs else { return }

        self.sessionIDs = sessionIDs
        rows = page.map(makeRows) ?? []
    }

    func loadMore() {
        guard let page, let cursor = page.endCursor, !isLoadingMore, phase == .loaded else { return }

        isLoadingMore = true
        let query = query
        Task {
            let next = await Task.detached { PullRequestStatus.itemList(query, after: cursor) }.value
            isLoadingMore = false
            guard query == self.query, let next, let current = self.page else { return }

            apply(current.appending(next), for: query)
        }
    }

    func refreshCounts(repositories: [String], force: Bool = false) {
        guard countsLoading == nil, force || countsFetchedAt.timeIntervalSinceNow < -ItemListCache.lifetime else { return }

        let named = repositories.sorted().prefix(Self.repositoryLimit)
        let scopes = [ItemKind.pullRequest, .issue].flatMap { kind in
            ItemListScope.saved(kind) + named.map { ItemListScope(kind: kind, filter: .repository($0)) }
        }
        countsFetchedAt = .now
        #if DEBUG
        if Snapshot.output != nil { return counts.merge(Snapshot.itemCounts(for: scopes)) { $1 } }
        #endif
        countsLoading = Task {
            let fetched = await Task.detached { PullRequestStatus.itemCounts(scopes) }.value
            countsLoading = nil
            guard let fetched else { return }

            counts.merge(fetched) { $1 }
            cache.counts = counts
            save()
        }
    }

    private func load(force: Bool = false) {
        loading?.cancel()
        let query = query
        let cached = cache.pages[query.key]
        page = cached?.page
        rows = cached.map { makeRows($0.page) } ?? []
        refreshFilters()
        phase = cached == nil ? .loading : .loaded
        if let cached, !force, ItemListCache.isFresh(cached, now: .now) { return }

        #if DEBUG
        if Snapshot.output != nil { return apply(Snapshot.itemListPage(for: query), for: query) }
        #endif
        loading = Task {
            let fetched = await Task.detached { PullRequestStatus.itemList(query) }.value
            guard !Task.isCancelled, query == self.query else { return }
            guard let fetched else {
                if page == nil { phase = .failed }
                return
            }

            apply(fetched, for: query)
        }
    }

    private func apply(_ next: ItemListPage, for query: ItemListQuery) {
        phase = .loaded
        cache.pages[query.key] = ItemListCache.Entry(page: next, fetchedAt: .now)
        counts[query.scope] = ItemListCounts(open: next.openCount, closed: next.closedCount)
        cache.counts = counts
        save()
        guard next != page else { return }

        page = next
        rows = makeRows(next)
        refreshFilters()
    }

    private func makeRows(_ page: ItemListPage) -> [ItemRow] {
        page.items.map { ItemRow(item: $0, sessionIDs: sessionIDs[$0.id] ?? []) }
    }

    private func refreshFilters() {
        let items = page?.items ?? []
        authors = Set(items.compactMap(\.author)).sorted()
        labels = Set(items.flatMap { $0.labels.map(\.name) }).sorted()
    }

    private func save() {
        guard let file else { return }

        saving?.cancel()
        saving = Task {
            guard await (try? Task.sleep(for: .seconds(2))) != nil else { return }

            var snapshot = cache
            await Task.detached {
                snapshot.prune(now: .now)
                snapshot.save(to: file)
            }.value
        }
    }
}
