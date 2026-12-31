import AppKit
import BerthCore
import Foundation

extension Store {
    var windowUndoManager: UndoManager? { (NSApp?.keyWindow ?? NSApp?.windows.first)?.undoManager }

    func trashFile(_ path: String, root: String, in model: ReviewModel) {
        let trashing = Task { try await MachineFiles.trash(root + "/" + path) }
        windowUndoManager?.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated { store.restoreFile(from: trashing, path: path, root: root, in: model) }
        }
        windowUndoManager?.setActionName("Delete \((path as NSString).lastPathComponent)")
        Task {
            do {
                _ = try await trashing.value
            } catch {
                return await show(error)
            }

            closeTabs(of: path, in: model)
            refreshFiles()
        }
    }

    private func closeTabs(of path: String, in model: ReviewModel) {
        let removed = model.tabs.filter { tab in
            let document = tab.document
            return document.pullRequestLink == nil && document.compare?.isHistorical != true && document.root == nil && (document.path == path || document.path.hasPrefix(path + "/"))
        }
        for tab in removed {
            clearReviewMarks(path: tab.document.path)
            model.close(tab.id)
        }
    }

    private func show(_ error: any Error) async {
        guard let window = NSApp.keyWindow ?? NSApp.windows.first else { return }

        await NSAlert(error: error).beginSheetModal(for: window)
    }

    private func restoreFile(from trashing: Task<String?, any Error>, path: String, root: String, in model: ReviewModel) {
        windowUndoManager?.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated { store.trashFile(path, root: root, in: model) }
        }
        windowUndoManager?.setActionName("Delete \((path as NSString).lastPathComponent)")
        Task {
            guard let trashed = try? await trashing.value else { return }

            do {
                try await MachineFiles.move(trashed, to: root + "/" + path)
            } catch {
                return await show(error)
            }

            refreshFiles()
        }
    }

    func refreshFiles() {
        for files in filesModels.values { files.reload() }
        Task { await refreshReview() }
    }
}
