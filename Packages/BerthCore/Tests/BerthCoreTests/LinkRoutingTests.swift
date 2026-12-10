@testable import BerthCore
import Foundation
import Testing

struct LinkRoutingTests {
    @Test func routesGitHubLinksToBerth() throws {
        for text in ["https://github.com/acme/repo/pull/1", "http://www.GITHUB.com/acme/repo/issues/1"] {
            #expect(try LinkDestination.resolve(#require(URL(string: text))) == .berth)
        }
    }

    @Test func routesOtherWebLinksToTheSystem() throws {
        for text in ["https://example.com", "https://github.com.example.com", "https://gist.github.com"] {
            #expect(try LinkDestination.resolve(#require(URL(string: text))) == .system)
        }
    }

    @Test func rejectsURLsTheBrowserDisallows() throws {
        for text in ["ftp://github.com", "mailto:user@github.com", "https://user@github.com", "https:/github.com", "github.com"] {
            #expect(try LinkDestination.resolve(#require(URL(string: text))) == .system)
        }
    }
}
