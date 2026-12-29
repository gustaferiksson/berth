import BerthCore
import Foundation

extension Store {
    nonisolated static func folders(of sessions: [SessionSummary]) -> [(path: String, sessions: Int, lastActivity: Date)] {
        Dictionary(grouping: sessions, by: \.checkout)
            .map { (path: $0.key, sessions: $0.value.count, lastActivity: $0.value.map(\.lastActivity).max() ?? .distantPast) }
            .sorted { $0.lastActivity > $1.lastActivity }
    }

    // Stat calls can block on sleeping or unmounted volumes, so the launcher reads a list built off the main thread.
    func refreshLauncherFolders() {
        guard launcherFoldersTask == nil else { return }

        let delay: Duration = launcherFolders.isEmpty ? .zero : .seconds(1)
        launcherFoldersTask = Task {
            try? await Task.sleep(for: delay)
            launcherFoldersTask = nil
            let sessions = activeSessions + archivedSessions
            let folders = await Task.detached(priority: .utility) {
                Self.folders(of: sessions)
                    .filter { folder in MachinePath.isElsewhere(folder.path) || assertingOffMain { FileManager.default.fileExists(atPath: folder.path) } }
                    .map { Launcher.Folder(path: $0.path, sessions: $0.sessions, lastActivity: $0.lastActivity) }
            }.value
            let listed = Set(folders.map(\.path))
            launcherFolders = folders + machines.connections.compactMap(\.home).filter { !listed.contains($0) }.map { Launcher.Folder(path: $0, sessions: 0, lastActivity: nil) }
        }
    }

    func checkout(of folder: String) -> String {
        if let checkout = checkoutsByFolder[folder] { return checkout }

        let checkout = RepositoryRoot.checkout(folder)
        if !MachinePath.isElsewhere(folder) { checkoutsByFolder[folder] = checkout }
        return checkout
    }
}
