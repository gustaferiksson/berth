import BerthCore
import SwiftUI

extension ReviewFileList {
    var filterQuery: String { model.fileFilter.trimmingCharacters(in: .whitespaces) }

    var isFiltering: Bool { !filterQuery.isEmpty }

    func matching(_ files: [ReviewFile]) -> [ReviewFile] {
        files.filter { $0.path.localizedStandardContains(filterQuery) }
    }

    private var filterSources: [(name: String, root: String?, model: ReviewModel, changes: ReviewChanges)] {
        let own = model.changes.map { (URL(filePath: ownRoot).lastPathComponent, String?.none, model, $0) }
        let others = extras.compactMap { extra in extra.model.changes.map { (extra.repository.name, String?.some(extra.repository.root), extra.model, $0) } }
        return ([own] + others).compactMap(\.self).filter { !matching($0.3.uncommitted).isEmpty || !matching($0.3.committed).isEmpty }
            .map { (name: $0.0, root: $0.1, model: $0.2, changes: $0.3) }
    }

    var filteredOrder: [ReviewDocument] {
        filterSources.flatMap { source in
            documents(matching(source.changes.uncommitted), compare: .uncommitted, in: source.model, root: source.root)
                + documents(matching(source.changes.committed), compare: .committed, in: source.model, root: source.root)
        } + sessionFileOrder
    }

    @ViewBuilder var filteredSections: some View {
        let sources = filterSources
        if sources.isEmpty, sessionFiles.isEmpty {
            Text("No matching files")
                .foregroundStyle(.secondary)
                .reviewRow(top: 6, bottom: 6)
        }
        ForEach(sources, id: \.root) { source in
            let uncommitted = matching(source.changes.uncommitted)
            let committed = matching(source.changes.committed)
            if sources.count > 1 || isStacked {
                ReviewSubheading(title: source.name, count: uncommitted.count + committed.count, files: uncommitted + committed)
            }
            if !uncommitted.isEmpty {
                ReviewSubheading(title: "Uncommitted", count: uncommitted.count, files: uncommitted)
                changeRows(uncommitted, compare: .uncommitted, changes: source.changes, in: source.model, root: source.root)
            }
            if !committed.isEmpty {
                ReviewSubheading(title: "Committed", count: committed.count, files: committed)
                changeRows(committed, compare: .committed, changes: source.changes, in: source.model, root: source.root)
            }
        }
    }

    func fileCount(of nodes: [ReviewFileTree]) -> Int {
        nodes.reduce(0) { $0 + ($1.children.map { fileCount(of: $0) } ?? 1) }
    }
}
