import AppKit
import BerthCore
import Foundation

extension Store {
    func trashFile(_ path: String, root: String, in model: ReviewModel) async {
        do {
            try FileManager.default.trashItem(at: URL(filePath: root).appending(path: path), resultingItemURL: nil)
        } catch {
            NSAlert(error: error).runModal()
            return
        }

        let removed = model.tabs.filter { tab in
            let document = tab.document
            return document.pullRequestLink == nil && document.compare?.isHistorical != true && document.root == nil && (document.path == path || document.path.hasPrefix(path + "/"))
        }
        for tab in removed {
            clearReviewMarks(path: tab.document.path)
            model.close(tab.id)
        }
        for files in filesModels.values { files.reload() }
        await refreshReview()
    }
}
