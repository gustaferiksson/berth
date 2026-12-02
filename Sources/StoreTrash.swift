import AppKit
import BerthCore
import Foundation

extension Store {
    var windowUndoManager: UndoManager? { (NSApp.keyWindow ?? NSApp.windows.first)?.undoManager }

    func trashFile(_ path: String, root: String, in model: ReviewModel) async {
        let original = URL(filePath: root).appending(path: path)
        var trashed: NSURL?
        do {
            try FileManager.default.trashItem(at: original, resultingItemURL: &trashed)
        } catch {
            NSAlert(error: error).runModal()
            return
        }

        if let trashed = trashed as URL? {
            let name = original.lastPathComponent
            windowUndoManager?.registerUndo(withTarget: self) { store in
                MainActor.assumeIsolated { _ = Task { await store.restoreFile(from: trashed, path: path, root: root, in: model) } }
            }
            windowUndoManager?.setActionName("Delete \(name)")
        }

        let removed = model.tabs.filter { tab in
            let document = tab.document
            return document.pullRequestLink == nil && document.compare?.isHistorical != true && document.root == nil && (document.path == path || document.path.hasPrefix(path + "/"))
        }
        for tab in removed {
            clearReviewMarks(path: tab.document.path)
            model.close(tab.id)
        }
        await refreshFiles()
    }

    func restoreFile(from trashed: URL, path: String, root: String, in model: ReviewModel) async {
        do {
            try FileManager.default.moveItem(at: trashed, to: URL(filePath: root).appending(path: path))
        } catch {
            NSAlert(error: error).runModal()
            return
        }

        windowUndoManager?.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated { _ = Task { await store.trashFile(path, root: root, in: model) } }
        }
        windowUndoManager?.setActionName("Delete \((path as NSString).lastPathComponent)")
        await refreshFiles()
    }

    private func refreshFiles() async {
        for files in filesModels.values { files.reload() }
        await refreshReview()
    }
}
