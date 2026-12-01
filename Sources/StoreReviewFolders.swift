import BerthCore
import Foundation

extension Store {
    static let addedReviewFoldersKey = "reviewAddedFolders"

    func dropMissingReviewFolders(of sessionID: String) {
        let present = (addedReviewFolders[sessionID] ?? []).filter { FileManager.default.fileExists(atPath: $0) }
        if present != addedReviewFolders[sessionID] ?? [] { addedReviewFolders[sessionID] = present.isEmpty ? nil : present }
    }

    func removeReviewFolder(_ root: String, from sessionID: String) {
        let kept = (addedReviewFolders[sessionID] ?? []).filter { $0 != root }
        addedReviewFolders[sessionID] = kept.isEmpty ? nil : kept
        if selectedSessionID == sessionID { prepareReviewModel() }
    }

    func updateReviewFolders(_ request: ControlRequest, in tabID: Tab.ID) async -> ControlResponse {
        guard UserDefaults.standard.bool(forKey: GeneralSettings.reviewKey) else { return .failure("Enable Review in Settings to add folders") }
        guard let caller = tabs.first(where: { $0.id == tabID }),
              let target = caller.kind == .claude ? caller : tabs.first(where: { $0.id == caller.parentTabID && $0.kind == .claude }),
              let sessionID = target.sessionID
        else { return .failure("Run berth review from a session or its terminal") }

        let added = addedReviewFolders[sessionID] ?? []
        if request.operation == .reviewFolders {
            return ControlResponse(folders: added.map { ControlReviewFolder(path: $0, branch: reviewModels[Self.reviewKey(sessionID, root: $0)]?.changes?.branch) })
        }
        guard let path = request.path, path.hasPrefix("/") else { return .failure("Pass a folder") }

        let resolved = URL(filePath: path).resolvingSymlinksInPath().path
        if request.operation == .reviewRemoveFolder {
            guard let root = added.first(where: { URL(filePath: $0).resolvingSymlinksInPath().path == resolved }) else { return .failure("\(path) is not an added Review folder. Run berth review folders to list them") }

            removeReviewFolder(root, from: sessionID)
            return ControlResponse(text: "Removed \(URL(filePath: root).lastPathComponent) from Review")
        }
        if let base = request.base, !ControlReviewMarks.isValidBase(base) { return .failure(ControlReviewMarks.baseMessage) }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { return .failure("No folder \(path)") }

        let changes: ReviewChanges
        do {
            changes = try await ReviewGit.changes(in: path, preferredBase: { _, _ in (request.base, nil) })
        } catch ReviewGitError.notARepository {
            return .failure("\(path) is not inside a Git work tree")
        } catch {
            return .failure("Couldn’t read Git changes in \(path)")
        }
        if let base = request.base, changes.base != base { return .failure("Couldn’t compare \(changes.branch) with \(base). It needs a common ancestor, and the default branch has nothing to compare with") }

        let session = try? await ReviewGit.gitDirectories(in: target.folder).directory
        let folder = try? await ReviewGit.gitDirectories(in: changes.root).directory
        guard session == nil || session != folder else { return .failure("\(changes.root) is this session’s own folder, which Review already shows") }

        if let base = request.base {
            var picks = UserDefaults.standard.dictionary(forKey: ReviewModel.baseBranchesKey) as? [String: [String: String]] ?? [:]
            picks[changes.root, default: [:]][changes.branch] = base
            UserDefaults.standard.set(picks, forKey: ReviewModel.baseBranchesKey)
        }
        let summary = "\(URL(filePath: changes.root).lastPathComponent) (\(changes.branch))"
        guard !added.contains(changes.root) else { return ControlResponse(text: "\(summary) is already in Review") }

        addedReviewFolders[sessionID] = added + [changes.root]
        if selectedSessionID == sessionID {
            showsReviewPanel = true
            isHarborShown = false
            prepareReviewModel()
        }
        return ControlResponse(text: "Added \(summary) to Review")
    }
}
