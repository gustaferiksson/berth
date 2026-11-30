@testable import BerthCore
import Foundation
import Testing

struct WebAddressTests {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "berth-web-address-" + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root.appending(path: "site"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appending(path: "empty"), withIntermediateDirectories: true)
        try Data("<h1>Hi</h1>".utf8).write(to: root.appending(path: "site/index.html"))
        try Data("<h1>Spaced</h1>".utf8).write(to: root.appending(path: "my page.html"))
        return root.resolvingSymlinksInPath()
    }

    @Test func agentURLAcceptsAbsoluteRelativeAndFileURLs() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }

        let page = root.appending(path: "my page.html")
        #expect(WebAddress.agentURL(page.path, relativeTo: "/") == page)
        #expect(WebAddress.agentURL("my page.html", relativeTo: root.path) == page)
        #expect(WebAddress.agentURL("./site/../my page.html", relativeTo: root.path) == page)
        #expect(WebAddress.agentURL(page.absoluteString, relativeTo: "/") == page)
        #expect(WebAddress.agentURL("https://example.com/a", relativeTo: "/")?.absoluteString == "https://example.com/a")
    }

    @Test func agentURLOpensAFolderThroughItsIndex() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(WebAddress.agentURL("site", relativeTo: root.path) == root.appending(path: "site/index.html"))
        #expect(WebAddress.agentURL(root.appending(path: "site").absoluteString, relativeTo: "/") == root.appending(path: "site/index.html"))
        #expect(WebAddress.agentURL("empty", relativeTo: root.path) == nil)
    }

    @Test func agentURLRejectsEverythingElse() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }

        for text in [
            "", "  ", "missing.html", "file:///nonexistent/berth/page.html", "file://example.com" + root.path,
            "javascript:alert(1)", "data:text/html,<h1>x</h1>", "about:blank", "ftp://example.com/a", "localhost:3000",
            "https://user@example.com/", "http://",
        ] {
            #expect(WebAddress.agentURL(text, relativeTo: root.path) == nil, "\(text)")
        }
    }

    @Test func addressBarResolvesAbsolutePathsToFiles() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }

        let page = root.appending(path: "my page.html")
        #expect(WebAddress.resolve(page.path, searchTemplate: "https://example.com/?q=%s") == page)
        #expect(WebAddress.resolve(page.absoluteString, searchTemplate: "https://example.com/?q=%s") == page)
        #expect(WebAddress.resolve("/missing/berth.html", searchTemplate: "https://example.com/?q=%s")?.host() == "example.com")
    }

    @Test func fileVisitsStayOutOfHistory() {
        var history = BrowserHistory()
        history.record(url: URL(filePath: "/tmp/page.html"), title: "Page", at: .now)

        #expect(history.entries.isEmpty)
    }
}
