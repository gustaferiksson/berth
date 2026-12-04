@testable import BerthCore
import Testing

struct LanguageServerCompletionRankingTests {
    private let imports = ["AthenaClient", "DynamoDBClient", "ExecutionStatus", "BatchGetItemCommand", "GetQueryExecutionCommand", "GetTableMetadataCommand", "tenantId", "tenantIds", "tenantName"]

    private func ranked(_ word: String, _ labels: [String]) -> [String] {
        LanguageServerCompletionRanking.rank(labels.map { LanguageServerCompletionItem(label: $0) }, word: word).items.map(\.label)
    }

    @Test func tenantPrefixDropsUnrelatedAndPutsExactParameterFirst() {
        let result = ranked("tenantI", imports)
        #expect(result == ["tenantId", "tenantIds"])
    }

    @Test func prefixBeatsInnerWordMatch() {
        let result = ranked("Get", imports)
        #expect(Set(result.prefix(2)) == ["GetQueryExecutionCommand", "GetTableMetadataCommand"])
        #expect(result.contains("BatchGetItemCommand"))
    }

    @Test func camelCaseHumpsMatch() {
        #expect(ranked("gqe", imports).first == "GetQueryExecutionCommand")
        #expect(ranked("DDB", imports).first == "DynamoDBClient")
    }

    @Test func matchingIsCaseInsensitiveButExactCaseWins() {
        #expect(ranked("athena", imports) == ["AthenaClient"])
        #expect(ranked("tenantid", ["tenantid", "tenantId"]).first == "tenantid")
    }

    @Test func nonMatchingIsNil() {
        #expect(LanguageServerCompletionRanking.score(of: "xyz", in: "tenantId") == nil)
        #expect(LanguageServerCompletionRanking.score(of: "tenantIdd", in: "tenantId") == nil)
        #expect(LanguageServerCompletionRanking.score(of: "nt", in: "tenantId") == nil)
    }

    @Test func emptyWordKeepsSortTextOrder() {
        let items = [LanguageServerCompletionItem(label: "b", sortText: "1"), LanguageServerCompletionItem(label: "a", sortText: "2")]
        #expect(LanguageServerCompletionRanking.rank(items, word: "").items.map(\.label) == ["b", "a"])
    }

    @Test func filterTextIsMatchedInsteadOfLabel() {
        let items = [LanguageServerCompletionItem(label: "Other", filterText: "tenantId")]
        #expect(LanguageServerCompletionRanking.rank(items, word: "tenI").items.count == 1)
    }

    @Test func preselectedWinsAmongEqualScores() {
        let items = [LanguageServerCompletionItem(label: "fooA"), LanguageServerCompletionItem(label: "fooB", isPreselected: true)]
        let result = LanguageServerCompletionRanking.rank(items, word: "foo")
        #expect(result.items.map(\.label) == ["fooA", "fooB"])
        #expect(result.selected == 1)
    }

    @Test func preselectedLosesToBetterMatch() {
        let items = [LanguageServerCompletionItem(label: "foo"), LanguageServerCompletionItem(label: "foobar", isPreselected: true)]
        #expect(LanguageServerCompletionRanking.rank(items, word: "foo").selected == 0)
    }
}
