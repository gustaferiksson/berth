@testable import BerthCore
import Testing

struct CodexTrustTests {
    private let config = """
    model = "gpt-test"

    [projects."/Users/dev/acme/ledger"]
    trust_level = "trusted"

    [notice]
    hide = true

    [projects.'/Users/dev/acme/api']
    trust_level = 'trusted'

    [projects."/Users/dev/acme/legacy"]
    trust_level = "untrusted"
    """

    @Test func aTrustedFolderIsTrusted() {
        #expect(CodexTrust.isTrusted("/Users/dev/acme/ledger", repositoryRoot: nil, config: config))
    }

    @Test func aSingleQuotedKeyCounts() {
        #expect(CodexTrust.isTrusted("/Users/dev/acme/api", repositoryRoot: nil, config: config))
    }

    @Test func aWorktreeIsTrustedThroughItsRepositoryRoot() {
        #expect(CodexTrust.isTrusted("/Users/dev/acme/ledger.worktrees/fix", repositoryRoot: "/Users/dev/acme/ledger", config: config))
    }

    @Test func anExplicitlyUntrustedFolderIsNotTrusted() {
        #expect(!CodexTrust.isTrusted("/Users/dev/acme/legacy", repositoryRoot: nil, config: config))
    }

    @Test func aMissingEntryOrConfigIsNotTrusted() {
        #expect(!CodexTrust.isTrusted("/Users/dev/acme/web", repositoryRoot: "/Users/dev/acme/web", config: config))
        #expect(!CodexTrust.isTrusted("/Users/dev/acme/ledger", repositoryRoot: nil, config: ""))
    }

    @Test func aTrustLevelUnderAnotherTableDoesNotCount() {
        let other = """
        [projects."/Users/dev/acme/web"]
        [other]
        trust_level = "trusted"
        """
        #expect(!CodexTrust.isTrusted("/Users/dev/acme/web", repositoryRoot: nil, config: other))
    }
}
