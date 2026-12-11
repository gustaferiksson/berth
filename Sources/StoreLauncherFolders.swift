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
        let isFirst = launcherFolders.isEmpty
        let sessions = activeSessions + archivedSessions
        launcherFoldersTask?.cancel()
        launcherFoldersTask = Task {
            if !isFirst { try? await Task.sleep(for: .seconds(1)) }
            guard !Task.isCancelled else { return }

            let folders = await Task.detached(priority: .utility) {
                Self.folders(of: sessions)
                    .filter { FileManager.default.fileExists(atPath: $0.path) }
                    .map { Launcher.Folder(path: $0.path, sessions: $0.sessions, lastActivity: $0.lastActivity) }
            }.value
            guard !Task.isCancelled else { return }

            launcherFolders = folders
        }
    }

    func checkout(of folder: String) -> String {
        if let checkout = checkoutsByFolder[folder] { return checkout }

        let checkout = RepositoryRoot.checkout(folder)
        checkoutsByFolder[folder] = checkout
        return checkout
    }
}
