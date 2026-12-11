#if DEBUG
import BerthCore
import Foundation

extension Snapshot {
    static func showChangedFiles(_ paths: [String], store: Store, model: ReviewModel) async {
        if let changed = paths.first, let clean = UserDefaults.standard.string(forKey: "snapshotReviewChangedFilesClean") {
            await probeReviewChanges(store: store, model: model, changed: changed, clean: clean)
        }
        store.showChanges(opening: paths)
    }

    private static func probeReviewChanges(store: Store, model: ReviewModel, changed: String, clean: String) async {
        guard let session = store.sessionTab else { return }

        let deadline = Date.now + 30
        while Date.now < deadline, model.changes == nil, model.error == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let root = model.changes.map({ URL(filePath: $0.root).resolvingSymlinksInPath().path }) else {
            FileHandle.standardError.write(Data("review changes probe found no loaded repository\n".utf8))
            exit(1)
        }

        let relative = { (path: String) in String(URL(filePath: path).resolvingSymlinksInPath().path.dropFirst(root.count + 1)) }
        func waited(_ limit: Duration, until condition: () -> Bool) async -> Duration? {
            let started = ContinuousClock.now
            while ContinuousClock.now - started < limit {
                if condition() { return ContinuousClock.now - started }
                try? await Task.sleep(for: .milliseconds(10))
            }
            return nil
        }
        func settle() async {
            _ = await waited(.seconds(30)) { !model.isLoading }
            try? await Task.sleep(for: .seconds(1))
        }
        var failures: [String] = []

        await ReviewGit.resetFetchThrottle()
        store.sessionPanes[session.id] = .browser
        let paneBefore = store.shownPane
        store.showChanges(opening: [changed])
        let switched = await waited(.milliseconds(200)) { store.shownPane == .changes }
        if switched == nil { failures.append("browser-to-changes") }
        print("review changes case browser-to-changes \(switched == nil ? "FAIL" : "PASS"), pane \(paneBefore?.rawValue ?? "none") to \(store.shownPane?.rawValue ?? "none") after \(switched.map { "\($0)" } ?? "over 200 ms")")
        await settle()

        let cleanPath = relative(clean)
        store.showChanges(opening: [clean])
        let cleanOpened = await waited(.seconds(10)) { model.selectedDocument?.path == cleanPath }
        if cleanOpened == nil { failures.append("clean-committed-file") }
        print("review changes case clean-committed-file \(cleanOpened == nil ? "FAIL" : "PASS"), default branch \(model.changes?.isDefaultBranch == true), selected \(model.selectedDocument.map { "\($0.path) compare \($0.compare.map { "\($0)" } ?? "none")" } ?? "none") after \(cleanOpened.map { "\($0)" } ?? "over 10 s")")
        await settle()

        await model.load()
        await settle()
        model.open(ReviewDocument(path: cleanPath, compare: nil))
        let changedPath = relative(changed)
        let loadsBefore = model.loadCount
        store.showChanges(opening: [changed])
        let changedOpened = await waited(.milliseconds(300)) { model.selectedDocument?.path == changedPath && model.selectedDocument?.compare != nil }
        let loadsAfter = model.loadCount
        if changedOpened == nil || loadsAfter != loadsBefore { failures.append("loaded-diff-file") }
        print("review changes case loaded-diff-file \(changedOpened == nil || loadsAfter != loadsBefore ? "FAIL" : "PASS"), selected \(model.selectedDocument?.path ?? "none") after \(changedOpened.map { "\($0)" } ?? "over 300 ms"), load count \(loadsBefore) to \(loadsAfter)")
        await settle()

        guard !failures.isEmpty else { return }

        FileHandle.standardError.write(Data("review changes probe failed \(failures.joined(separator: ", "))\n".utf8))
        exit(1)
    }
}
#endif
