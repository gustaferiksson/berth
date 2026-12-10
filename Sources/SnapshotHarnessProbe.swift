#if DEBUG
import BerthCore
import Foundation

extension Snapshot {
    static func harnessProbe(store: Store) async {
        while !store.hasScanned { try? await Task.sleep(for: .milliseconds(50)) }
        if store.searchIndexTask == nil { store.updateSearchIndex() }
        while store.searchIndexVersion == 0 || store.searchIndexing != nil { try? await Task.sleep(for: .milliseconds(50)) }
        let sessions = store.activeSessions + store.archivedSessions
        let activities = store.searchIndex.activities
        for agent in Agent.allCases {
            guard let session = sessions.first(where: { $0.agent == agent }) else {
                print("probe \(agent.rawValue): no session")
                continue
            }

            let url = store.sessionIndex(for: agent).url(ofSession: session.id)
            var edits = TranscriptEdits(agent: agent)
            if let url { edits.read(url) }
            let entries = url.flatMap { agent.harness.readTranscript?($0, nil, [])?.entries } ?? []
            let refs = entries.flatMap { $0.imageRefs ?? [] }
            let image = url.flatMap { url in refs.first.flatMap { agent.harness.readImage($0.id, .thumbnail, url, nil) } }
            let excerpt = await HoverExcerpt.load(sessionID: session.id, agent: agent, index: store.sessionIndex(for: agent))
            let activity = activities[session.id]
            print("probe \(agent.rawValue): search hits \(store.searchIndex.search("walrus", in: [session]).count), prompts \(activity?.prompts.count ?? 0), replies \(activity?.replies.count ?? 0), tokens \(activity?.replies.map { $0.tokens.input + $0.tokens.output + $0.tokens.cacheRead } ?? []), edited \(edits.files.map { URL(filePath: $0).lastPathComponent }), hover \(excerpt.map { "\($0.prompt.prefix(20)) / \($0.reply?.prefix(20) ?? "-")" } ?? "none"), compaction \(entries.count { $0.name == "compaction" }), notices \(entries.filter { $0.name == "notice" }.map(\.text)), image refs \(refs.count), image bytes \(image?.count ?? 0)")
        }
    }
}
#endif
