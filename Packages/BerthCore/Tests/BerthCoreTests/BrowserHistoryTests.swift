import BerthCore
import Foundation
import Testing

struct BrowserHistoryTests {
    private let now = Date(timeIntervalSince1970: 172_800)
    private let searchTemplate = "https://search.example.com/?q=%s"

    @Test func recordsFragmentlessVisitsAndUpdatesTitles() throws {
        let url = try #require(URL(string: "https://acme.test/docs?topic=tools"))
        let intro = try #require(URL(string: "https://acme.test/docs?topic=tools#intro"))
        let tools = try #require(URL(string: "https://acme.test/docs?topic=tools#tools"))
        let other = try #require(URL(string: "http://example.com"))
        var history = BrowserHistory()
        history.record(url: intro, title: "Docs", at: now)
        history.record(url: other, title: "Example", at: now.addingTimeInterval(1))
        history.record(url: tools, title: "", at: now.addingTimeInterval(2))

        #expect(history.entries.map(\.id) == [url.absoluteString, other.absoluteString])
        #expect(history.entries.first?.visitCount == 2)
        #expect(history.entries.first?.lastVisit == now.addingTimeInterval(2))
        #expect(history.entries.first?.title == "Docs")

        history.record(url: url, title: "New docs", at: now.addingTimeInterval(3))
        #expect(history.entries.first?.title == "New docs")
        history.setTitle("Acme documentation", for: intro)
        history.setTitle("", for: url)
        try history.setTitle("Absent", for: #require(URL(string: "https://docs.acme.test")))
        #expect(history.entries.map(\.title) == ["Acme documentation", "Example"])
        #expect(history.entries.first?.visitCount == 3)
        #expect(history.entries.first?.lastVisit == now.addingTimeInterval(3))
        #expect(try JSONDecoder().decode(BrowserHistory.self, from: JSONEncoder().encode(history)) == history)

        history.remove(ids: [url.absoluteString])
        #expect(history.entries.map(\.url) == [other])
        history.clear()
        #expect(history.entries.isEmpty)
    }

    @Test func ignoresDisallowedURLs() throws {
        var history = BrowserHistory()
        for text in ["about:blank", "ftp://example.com", "file:///tmp/example.html", "https://user:pass@acme.test"] {
            try history.record(url: #require(URL(string: text)), title: text, at: now)
        }

        #expect(history.entries.isEmpty)
    }

    @Test func capsHistoryByLastVisit() throws {
        var history = BrowserHistory()
        let oldest = try #require(URL(string: "https://example.com/oldest"))
        for index in 0..<BrowserHistory.limit {
            try history.record(url: #require(URL(string: "https://example.com/\(index)")), title: "", at: now.addingTimeInterval(Double(index)))
        }
        history.record(url: oldest, title: "", at: now.addingTimeInterval(-1))
        #expect(history.entries.count == BrowserHistory.limit)
        #expect(history.entries.last?.url.absoluteString == "https://example.com/0")

        let newest = try #require(URL(string: "https://example.com/newest"))
        history.record(url: newest, title: "", at: now.addingTimeInterval(Double(BrowserHistory.limit)))
        #expect(history.entries.count == BrowserHistory.limit)
        #expect(history.entries.first?.url == newest)
        #expect(history.entries.last?.url.absoluteString == "https://example.com/1")
    }

    @Test func matchesTokensAndGroupsByCalendarDay() throws {
        let docs = try #require(URL(string: "https://docs.acme.test/start"))
        let support = try #require(URL(string: "https://acme.test/help"))
        let lab = try #require(URL(string: "https://acme.test/lab"))
        var history = BrowserHistory()
        history.record(url: docs, title: "Setup Guide", at: now.addingTimeInterval(-1))
        history.record(url: support, title: "Support Guide", at: now.addingTimeInterval(1))
        history.record(url: lab, title: "Lab", at: now.addingTimeInterval(2))

        #expect(history.entries(matching: "  GUIDE\tacme.test\n").map(\.url) == [support, docs])
        #expect(history.entries(matching: "guide lab").isEmpty)
        #expect(history.entries(matching: "https").isEmpty)
        #expect(history.entries(matching: " \t") == history.entries)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let days = history.days(matching: "", calendar: calendar)
        #expect(days.map(\.id) == [now, now.addingTimeInterval(-86_400)])
        #expect(days.map { $0.entries.map(\.url) } == [[lab, support], [docs]])
        #expect(history.days(matching: "guide", calendar: calendar).map { $0.entries.map(\.url) } == [[support], [docs]])
    }

    @Test func ranksTabsThenHostPrefixThenFrecency() throws {
        let host = try #require(URL(string: "https://www.acme.test"))
        let frequent = try #require(URL(string: "https://example.com/frequent"))
        let recent = try #require(URL(string: "https://example.com/recent"))
        let stale = try #require(URL(string: "https://example.com/stale"))
        let tab = BrowserSuggestions.OpenTab(id: "tab-a", url: recent, title: "Acme tab")
        var history = BrowserHistory()
        history.record(url: host, title: "Home", at: now.addingTimeInterval(-2_419_200))
        for _ in 0..<2 {
            history.record(url: frequent, title: "Acme", at: now.addingTimeInterval(-86_400))
            history.record(url: stale, title: "Acme", at: now.addingTimeInterval(-1_209_600))
        }
        history.record(url: recent, title: "Acme", at: now)

        let ranked = BrowserSuggestions.suggestions(for: "acme", history: history, openTabs: [], searchTitle: "Example", searchTemplate: searchTemplate, now: now)
        #expect(ranked.items.dropLast().map(\.url) == [host, frequent, recent, stale])

        let withTab = BrowserSuggestions.suggestions(for: "acme", history: history, openTabs: [tab], searchTitle: "Example", searchTemplate: searchTemplate, now: now)
        #expect(withTab.items.map(\.kind) == [.openTab(id: tab.id), .history, .history, .history, .search])
        #expect(withTab.items.first?.title == tab.title)
        #expect(withTab.items.dropLast().map(\.url) == [recent, host, frequent, stale])
        #expect(withTab.completion == nil)
    }

    @Test func completesHostAndVisitedPathUsingTheTypedPrefix() throws {
        var history = BrowserHistory()
        try history.record(url: #require(URL(string: "https://www.acme.test/analytics")), title: "Analytics", at: now)

        let host = BrowserSuggestions.suggestions(for: "AC", history: history, openTabs: [], searchTitle: "Example", searchTemplate: searchTemplate, now: now)
        #expect(host.completion == "ACme.test")
        let path = BrowserSuggestions.suggestions(for: "acme.test/an", history: history, openTabs: [], searchTitle: "Example", searchTemplate: searchTemplate, now: now)
        #expect(path.completion == "acme.test/analytics")
        #expect(path.items.map(\.kind) == [.history, .url, .search])
        let address = BrowserSuggestions.suggestions(for: "https://www.acme.test/an", history: history, openTabs: [], searchTitle: "Example", searchTemplate: searchTemplate, now: now)
        #expect(address.completion == nil)
        let whitespace = BrowserSuggestions.suggestions(for: " ac", history: history, openTabs: [], searchTitle: "Example", searchTemplate: searchTemplate, now: now)
        #expect(whitespace.completion == nil)
    }

    @Test func capsMatchesAndLeavesRoomForActions() throws {
        var history = BrowserHistory()
        var tabs: [BrowserSuggestions.OpenTab] = []
        for index in 0..<9 {
            let url = try #require(URL(string: "https://acme.test/\(index)"))
            history.record(url: url, title: "Acme", at: now.addingTimeInterval(Double(index)))
            if index < 3 {
                tabs.append(.init(id: String(index), url: url, title: "Acme"))
            }
        }

        let query = BrowserSuggestions.suggestions(for: "acme", history: history, openTabs: tabs, searchTitle: "Example", searchTemplate: searchTemplate, now: now)
        #expect(query.items.map(\.kind) == [.openTab(id: "0"), .openTab(id: "1"), .history, .history, .history, .history, .history, .search])
        #expect(!query.items.contains { $0.url == tabs[2].url })

        let address = BrowserSuggestions.suggestions(for: "acme.test", history: history, openTabs: tabs, searchTitle: "Example", searchTemplate: searchTemplate, now: now)
        #expect(address.items.map(\.kind) == [.openTab(id: "0"), .openTab(id: "1"), .history, .history, .history, .history, .url, .search])
    }

    @Test func offersNavigationAndKeepsSearchLast() {
        let address = BrowserSuggestions.suggestions(for: "localhost:3000", history: BrowserHistory(), openTabs: [], searchTitle: "Example Search", searchTemplate: searchTemplate)
        #expect(address.items.map(\.kind) == [.url, .search])
        #expect(address.items.first?.url.absoluteString == "http://localhost:3000")
        #expect(address.items.last?.title == "Search Example Search for localhost:3000")
        #expect(address.items.last?.url.absoluteString == "https://search.example.com/?q=localhost%3A3000")

        let query = "docs & tools"
        let search = BrowserSuggestions.suggestions(for: query, history: BrowserHistory(), openTabs: [], searchTitle: "Example Search", searchTemplate: searchTemplate)
        #expect(search.items.map(\.kind) == [.search])
        #expect(search.items.first?.url == WebAddress.resolve(query, searchTemplate: searchTemplate))
        #expect(search.items.first?.url.absoluteString == "https://search.example.com/?q=docs%20%26%20tools")

        let limited = BrowserSuggestions.suggestions(for: "localhost:3000", history: BrowserHistory(), openTabs: [], searchTitle: "Example Search", searchTemplate: searchTemplate, limit: 1)
        #expect(limited.items.map(\.kind) == [.search])
        let empty = BrowserSuggestions.suggestions(for: " \t", history: BrowserHistory(), openTabs: [], searchTitle: "Example Search", searchTemplate: searchTemplate)
        #expect(empty.items.isEmpty)
        #expect(empty.completion == nil)
    }

    @Test func resolvesAddressesAndSearchesAsBefore() {
        for (input, expected) in [
            ("  acme.test  ", "https://acme.test"),
            ("localhost:3000", "http://localhost:3000"),
            ("about:blank", "about:blank"),
            ("file:///tmp/example.html", "file:///tmp/example.html"),
            ("docs & tools", "https://search.example.com/?q=docs%20%26%20tools"),
        ] {
            #expect(WebAddress.resolve(input, searchTemplate: searchTemplate)?.absoluteString == expected)
        }
        #expect(WebAddress.resolve(" \n", searchTemplate: searchTemplate) == nil)
    }
}
