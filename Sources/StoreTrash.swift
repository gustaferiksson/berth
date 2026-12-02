import AppKit
import BerthCore
import Foundation

extension Store {
    var windowUndoManager: UndoManager? { (NSApp.keyWindow ?? NSApp.windows.first)?.undoManager }

    func trashFile(_ path: String, root: String, in model: ReviewModel) {
        let original = URL(filePath: root).appending(path: path)
        var trashed: NSURL?
        do {
            try FileManager.default.trashItem(at: original, resultingItemURL: &trashed)
        } catch {
            NSAlert(error: error).runModal()
            return
        }

        if let trashed = trashed as URL? {
            windowUndoManager?.registerUndo(withTarget: self) { store in
                MainActor.assumeIsolated { store.restoreFile(from: trashed, path: path, root: root, in: model) }
            }
            windowUndoManager?.setActionName("Delete \(original.lastPathComponent)")
        }

        let removed = model.tabs.filter { tab in
            let document = tab.document
            return document.pullRequestLink == nil && document.compare?.isHistorical != true && document.root == nil && (document.path == path || document.path.hasPrefix(path + "/"))
        }
        for tab in removed {
            clearReviewMarks(path: tab.document.path)
            model.close(tab.id)
        }
        refreshFiles()
    }

    private func restoreFile(from trashed: URL, path: String, root: String, in model: ReviewModel) {
        do {
            try FileManager.default.moveItem(at: trashed, to: URL(filePath: root).appending(path: path))
        } catch {
            NSAlert(error: error).runModal()
            return
        }

        windowUndoManager?.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated { store.trashFile(path, root: root, in: model) }
        }
        windowUndoManager?.setActionName("Delete \((path as NSString).lastPathComponent)")
        refreshFiles()
    }

    private func refreshFiles() {
        for files in filesModels.values { files.reload() }
        Task { await refreshReview() }
    }
}
