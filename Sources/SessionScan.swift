import BerthCore
import Foundation

nonisolated struct SessionScan: Sendable {
    struct Indexes: Sendable {
        var claude: TranscriptIndex
        var codex: CodexIndex
        var antigravity: AntigravityIndex
    }

    struct Result: Sendable {
        let indexes: Indexes
        let summaries: [SessionSummary]
        let roots: [String: String]
        let checkouts: [String: String]
        let catalog: [String: (window: Int?, name: String?)]
        let existingPaths: Set<String>
        let missingPaths: Set<String>
    }

    let indexes: Indexes
    let enabled: Set<Agent>
    let roots: [String: String]
    let checkouts: [String: String]
    let knownModels: [String: (window: Int?, name: String?)]
    let fixtures: [SessionSummary]?
    let fakeContexts: [String: SessionContext]
    let catalogDirectory: URL
    let extraPaths: Set<String>

    @concurrent func run() async -> Result {
        async let claude = Task.detached { [indexes, enabled] in
            var index = indexes.claude
            let found = enabled.contains(.claude) ? LaunchTiming.measure("claude") { index.refresh() } : []
            return (index, found)
        }.value
        async let codex = Task.detached { [indexes, enabled] in
            var index = indexes.codex
            let found = enabled.contains(.codex) ? LaunchTiming.measure("codex") { index.refresh() } : []
            return (index, found)
        }.value
        async let antigravity = Task.detached { [indexes, enabled] in
            var index = indexes.antigravity
            let found = enabled.contains(.antigravity) ? LaunchTiming.measure("antigravity") { index.refresh() } : []
            return (index, found)
        }.value
        let (claudeIndex, claudeFound) = await claude
        let (codexIndex, codexFound) = await codex
        let (antigravityIndex, antigravityFound) = await antigravity
        return LaunchTiming.measure("resolve") {
            resolved(claudeFound + codexFound + antigravityFound, indexes: Indexes(claude: claudeIndex, codex: codexIndex, antigravity: antigravityIndex))
        }
    }

    private func resolved(_ refreshed: [SessionSummary], indexes: Indexes) -> Result {
        let unchecked = Set((fixtures ?? refreshed).map(\.cwd)).filter { path in checkouts[path] == nil && assertingOffMain { FileManager.default.fileExists(atPath: path) } }
        let checkouts = checkouts.merging(unchecked.map { ($0, RepositoryRoot.checkout($0)) }) { $1 }
        let missing = Set(refreshed.filter { $0.agent.harness.supports(.contextSize) && $0.context?.window == nil }.compactMap(\.context?.model)).subtracting(knownModels.keys)
        let catalogFiles = missing.isEmpty ? [] : assertingOffMain { (try? FileManager.default.contentsOfDirectory(at: catalogDirectory, includingPropertiesForKeys: nil)) ?? [] }
        let catalogs = assertingOffMain { catalogFiles.compactMap { try? Data(contentsOf: $0) } }
        let catalog = knownModels.merging(missing.map { ($0, TranscriptActivity.catalogModel($0, catalogs: catalogs)) }) { $1 }
        let summaries = (fixtures ?? refreshed).map { summary in
            var summary = summary
            summary.checkout = checkouts[summary.cwd] ?? summary.originalCwd ?? summary.cwd
            if summary.branch == nil, let branch = RepositoryRoot.currentBranch(summary.cwd) {
                summary.branch = branch
                summary.branches = [branch]
            }
            let resolvesWindow = summary.agent.harness.supports(.contextSize) && summary.context?.window == nil
            let model = resolvesWindow ? summary.context.flatMap { catalog[$0.model] } : nil
            if resolvesWindow {
                summary.context?.window = model?.window
                summary.context?.modelName = model?.name
            }
            summary.context = fakeContexts[summary.id] ?? summary.context
            return summary
        }
        let unresolved = Set(summaries.map(\.checkout)).filter { roots[$0] == nil }
        let mergedRoots = roots.merging(unresolved.map { ($0, RepositoryRoot.resolve($0)) }) { $1 }
        let probed = Set(summaries.map(\.cwd)).union(summaries.map(\.checkout)).union(mergedRoots.values).union(extraPaths)
        let existingPaths = assertingOffMain { Set(probed.filter { FileManager.default.fileExists(atPath: $0) }) }
        return Result(indexes: indexes, summaries: summaries, roots: mergedRoots, checkouts: checkouts, catalog: catalog, existingPaths: existingPaths, missingPaths: probed.subtracting(existingPaths))
    }
}
