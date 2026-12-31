import BerthCore
import Foundation
import Testing

struct PullRequestMemoryTests {
    private func link(_ number: Int, _ repository: String = "acme/billing") -> PullRequestLink {
        PullRequestLink(repository: repository, number: number)
    }

    @Test func keepsLinksTheTranscriptWindowNoLongerShows() {
        var memory = PullRequestMemory(storage: nil)
        _ = memory.merged([link(12), link(11), link(10)], of: "a")
        var restarted = PullRequestMemory(storage: memory.storage)

        #expect(restarted.merged([], of: "a") == [link(12), link(11), link(10)])
        #expect(restarted.merged([link(13), link(11)], of: "a") == [link(13), link(11), link(12), link(10)])
    }

    @Test func remembersAddedPullRequestsWithTheirCloneAndMatchesRepositoriesIgnoringCase() {
        var memory = PullRequestMemory(storage: nil)
        memory.add(link(7, "acme/api"), root: "/work/api", to: "a")
        _ = memory.merged([link(7, "Acme/API")], of: "a")

        #expect(memory.rooted(of: "a").map(\.root) == ["/work/api"])
        #expect(memory.merged([], of: "a").count == 1)
    }

    @Test func copiesASourceSessionsLinksToItsHandoffTarget() {
        var memory = PullRequestMemory(storage: nil)
        memory.add(link(7, "acme/api"), root: "/work/api", to: "source")
        memory.copy("source", to: "target")

        #expect(memory.merged([], of: "target") == [link(7, "acme/api")])
        #expect(memory.rooted(of: "target").map(\.root) == ["/work/api"])
        #expect(memory.merged([], of: "source") == [link(7, "acme/api")])
    }

    @Test func keepsAnUnlinkedPullRequestAwayUntilItIsLinkedAgain() {
        var memory = PullRequestMemory(storage: nil)
        _ = memory.merged([link(12), link(11)], of: "a")
        memory.setUnlinked(true, link(12, "Acme/Billing"), of: "a")
        var restarted = PullRequestMemory(storage: memory.storage)

        #expect(restarted.isUnlinked(link(12), of: "a"))
        #expect(restarted.merged([link(12), link(11)], of: "a") == [link(11)])
        #expect(restarted.merged([link(12)], of: "b") == [link(12)])

        restarted.setUnlinked(false, link(12), of: "a")
        #expect(restarted.merged([], of: "a") == [link(11), link(12)])
    }

    @Test func unlinksAPullRequestTheSessionNeverMentionedAndLinksItWhenShownInReview() {
        var memory = PullRequestMemory(storage: nil)
        memory.setUnlinked(true, link(7), of: "a")
        #expect(memory.isUnlinked(link(7), of: "a"))
        #expect(memory.merged([], of: "a").isEmpty)

        memory.add(link(7), root: "/work/billing", to: "a")
        #expect(!memory.isUnlinked(link(7), of: "a"))
        #expect(memory.merged([], of: "a") == [link(7)])
    }

    @Test func reportsWhenASessionHitTheLimit() {
        var memory = PullRequestMemory(storage: nil)
        _ = memory.merged((1..<PullRequestMemory.limit).map { link($0) }, of: "a")
        #expect(!memory.isFull("a"))

        _ = memory.merged([link(500)], of: "a")
        #expect(memory.isFull("a"))
        #expect(!memory.isFull("b"))
    }

    @Test func boundsEachSessionAndPrunesGoneSessions() {
        var memory = PullRequestMemory(storage: nil)
        _ = memory.merged((1...150).map { link($0) }, of: "a")
        _ = memory.merged([link(1)], of: "b")
        memory.prune(keeping: ["a"])

        #expect(memory.merged([], of: "a").count == PullRequestMemory.limit)
        #expect(memory.merged([], of: "b").isEmpty)
    }

    @Test func carriesLinksToTheSessionThatContinuedIt() {
        var memory = PullRequestMemory(storage: nil)
        _ = memory.merged([link(1)], of: "old")
        _ = memory.merged([link(2)], of: "new")
        memory.move("old", to: "new")

        #expect(memory.merged([], of: "new") == [link(2), link(1)])
        #expect(memory.merged([], of: "old").isEmpty)
    }

    @Test func theSameRepositoryInAnotherCaseIsOneLink() {
        let shownByAgent = link(212, "Acme/Billing")
        let fromTranscript = link(212, "acme/billing")
        let entries = [shownByAgent: "agent"].merging([fromTranscript: "transcript"]) { first, _ in first }

        #expect(entries.count == 1)
        #expect(Set([shownByAgent, fromTranscript]).count == 1)
    }

    @Test func ignoresUnreadableStorage() {
        var memory = PullRequestMemory(storage: "not json")

        #expect(memory.merged([], of: "a").isEmpty)
    }
}
