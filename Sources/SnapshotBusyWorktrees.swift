#if DEBUG
import BerthCore
import Foundation

extension Snapshot {
    static func busyWorktreeSessions(root: String, now: Date, otherwise: [SessionSummary]) -> [SessionSummary] {
        guard UserDefaults.standard.bool(forKey: "snapshotBusyWorktrees") else { return otherwise }

        return ["\(root)/acme/api.worktrees/fix-retry", "\(root)/acme/api/.claude/worktrees/trim-logs"].enumerated().map { index, folder in
            let name = (folder as NSString).lastPathComponent
            let gitDirectory = "\(root)/acme/api/.git/worktrees/\(name)"
            try? FileManager.default.createDirectory(atPath: gitDirectory, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try? "../..".write(toFile: gitDirectory + "/commondir", atomically: true, encoding: .utf8)
            try? "gitdir: \(gitDirectory)".write(toFile: folder + "/.git", atomically: true, encoding: .utf8)
            return SessionSummary(id: "busy-worktree-\(index)", cwd: folder, title: "Session in the \(name) worktree", lastActivity: now - 90 * Double(index + 1), branch: name)
        }
    }
}
#endif
