import AppKit
import BerthCore
import Foundation

extension ReviewModel {
    func apply(_ edit: LanguageServerWorkspaceEdit) -> Bool {
        guard let changes else { return false }

        let root = URL(filePath: changes.root).resolvingSymlinksInPath().path + "/"
        var applied = false
        for document in edit.documents where !document.edits.isEmpty {
            let target = document.url.resolvingSymlinksInPath().path
            guard target.hasPrefix(root) else { continue }

            let path = String(target.dropFirst(root.count))
            if let editor = editors[path], editor.window != nil, editor.isEditable {
                editor.applyEdits(document.edits.map { edit in
                    let start = editor.offset(of: edit.range.start)
                    return (range: NSRange(location: start, length: max(editor.offset(of: edit.range.end) - start, 0)), text: edit.newText)
                })
                applied = true
            } else if case let .text(text)? = try? ReviewGit.workingTreeText(path, in: changes.root) {
                save(LanguageServerTextEdit.apply(document.edits, to: text), to: path)
                applied = true
            }
        }
        return applied
    }

    func goToDefinition(_ location: LanguageServerLocation, from origin: LanguageServerRange) {
        guard let current = tabs.firstIndex(where: { $0.id == selectedTabID }), let document = definitionDocument(for: location.url.resolvingSymlinksInPath().path, from: tabs[current].document) else { return }

        tabs[current].history[tabs[current].index].range = origin
        reveal = (document, location.range)
        if document == tabs[current].document {
            guard location.range.start != origin.start else { return }

            tabs[current].history = Array(tabs[current].history.prefix(tabs[current].index + 1)) + [(document, location.range)]
            tabs[current].index += 1
            return
        }

        open(document)
        if let landed = tabs.firstIndex(where: { $0.id == selectedTabID }) { tabs[landed].history[tabs[landed].index].range = location.range }
    }

    private func definitionDocument(for target: String, from selected: ReviewDocument) -> ReviewDocument? {
        if let link = selected.pullRequestLink, let copy = pullRequestCopies[link], case let .range(_, head)? = selected.compare, let root = selected.root {
            let copyRoot = copy.folder.resolvingSymlinksInPath().path + "/"
            guard target.hasPrefix(copyRoot) else { return nil }

            let path = String(target.dropFirst(copyRoot.count))
            if let loaded = pullRequestFiles[ReviewPullRequestLocation(link: link, root: root)], loaded.files.contains(where: { $0.path == path && $0.status != .deleted }) {
                let changed = ReviewDocument(path: path, compare: loaded.compare, root: root, pullRequestLink: link)
                return changed.compare == selected.compare && path == selected.path ? selected : changed
            }

            if selected.path == path { return selected }

            let document = ReviewDocument(path: path, compare: .range(base: head, head: head), root: root, pullRequestLink: link)
            rangeFiles[document] = rangeFiles[document] ?? ReviewFile(path: path, oldPath: nil, status: .modified, additions: nil, deletions: nil)
            return document
        }
        guard selected.compare?.isHistorical != true, let root = changes.map({ URL(filePath: $0.root).resolvingSymlinksInPath().path + "/" }), target.hasPrefix(root) else { return nil }

        let path = String(target.dropFirst(root.count))
        let branchDocument = ReviewDocument(path: path, compare: .committed)
        if selected.compare == .committed, changes?.uncommitted.contains(where: { $0.path == path }) == false, listedFile(for: branchDocument).map({ $0.status != .deleted }) == true {
            return branchDocument
        }

        let isReadOnly = selected.compare == .committed && changes?.uncommitted.contains { $0.path == path } != false
        return selected.path == path && !isReadOnly ? selected : workingDocument(path)
    }
}
