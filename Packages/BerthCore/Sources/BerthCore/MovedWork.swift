import Foundation

/// The Git half of a moved session: a branch and its uncommitted changes, carried in a bundle.
public enum MovedWork {
    static let bundleName = "work.bundle"
    private static let maxRefs = 4000

    /// The first folder that is a checkout of the same repository, and the commits both have.
    public static func checkout(of main: String, among candidates: [String]) async -> (path: String, commits: [String])? {
        for candidate in candidates {
            let theirs = await (try? commits(of: main, in: candidate)) ?? []
            let ours = await (try? commits(of: candidate, in: main)) ?? []
            if !theirs.isEmpty || !ours.isEmpty { return (candidate, Array(Set(theirs + ours))) }
        }
        return nil
    }

    /// Lets the branch come back into this checkout, as long as nothing changes here in the meantime.
    public static func markMoved(_ work: SessionMove.Work, in folder: String) async throws {
        guard let branch = work.branch else { return }

        _ = try await line(["config", "branch.\(branch).berthMoved", work.state], in: folder)
    }

    private static func commits(of checkout: String, in other: String) async throws -> [String] {
        let refs = try await line(["for-each-ref", "--count=\(maxRefs)", "--sort=-creatordate", "--format=%(objectname)"], in: checkout)
        let head = try await line(["rev-parse", "HEAD"], in: checkout)
        let found = try await ReviewGit.git(["cat-file", "--batch-check=%(objectname) %(objecttype)"], in: other, input: Data("\(head)\n\(refs)\n".utf8))
        return String(decoding: found, as: UTF8.self).split(separator: "\n").filter { $0.hasSuffix(" commit") || $0.hasSuffix(" tag") }.map { String($0.prefix { $0 != " " }) }
    }

    static func pack(in folder: String, without known: [String], as id: String, into bundle: URL) async throws -> SessionMove.Work {
        let root = try await line(["rev-parse", "--show-toplevel"], in: folder)
        let subfolder = try await line(["rev-parse", "--show-prefix"], in: folder)
        let branch = try? await line(["symbolic-ref", "--quiet", "--short", "HEAD"], in: root)
        let upstream = try? await line(["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}"], in: root)
        let (head, tree) = try await state(of: root)
        let commit = try await line(["commit-tree", tree, "-p", head, "-m", "Moved by Berth"], in: root)
        let ref = "refs/berth/move/\(id)"
        _ = try await line(["update-ref", ref, commit], in: root)
        _ = try await ReviewGit.git(["bundle", "create", "--quiet", bundle.path, ref, "--stdin"], in: root, input: Data(known.map { "^\($0)\n" }.joined().utf8))
        _ = try await line(["update-ref", "-d", ref], in: root)
        return SessionMove.Work(branch: branch, upstream: upstream, subfolder: subfolder, state: "\(head) \(tree)")
    }

    static func place(_ work: SessionMove.Work, from bundle: URL, in root: String, as id: String) async throws -> String {
        let ref = "refs/berth/move/\(id)"
        _ = try await ReviewGit.git(["fetch", "--quiet", "--no-write-fetch-head", "--no-tags", bundle.path, "\(ref):\(ref)"], in: root)
        let head = try await line(["rev-parse", "\(ref)^"], in: root)
        let checkouts = try await PullRequestCheckout.listedWorktrees(in: root)
        let main = checkouts.first?.path ?? root
        let held = work.branch.flatMap { branch in checkouts.first { $0.branch == branch } }

        let path: String
        if let held, let old = await replaceableState(of: held.path, main: main, head: head, branch: work.branch ?? "") {
            path = held.path
            try await lay(ref, head: head, over: old, in: path)
            _ = try? await line(["config", "--unset", "branch.\(work.branch ?? "").berthMoved"], in: root)
        } else {
            let isFree = if let branch = work.branch, held == nil { await !holdsOtherCommits(branch, than: head, in: root) } else { false }
            let branch = isFree ? work.branch ?? "" : "\(work.branch ?? "session")-\(id.prefix(8))"
            path = PullRequestCheckout.worktreePath(root: main, branch: branch)
            _ = try await ReviewGit.git(["worktree", "add", "--quiet", "-B", branch, path, head], in: root)
            if let upstream = work.upstream { _ = try? await line(["branch", "--quiet", "--set-upstream-to=\(upstream)", branch], in: root) }
            try await lay(ref, head: head, over: (head, "\(head)^{tree}"), in: path)
        }
        _ = try await line(["update-ref", "-d", ref], in: root)

        let folder = path + "/" + work.subfolder
        return FileManager.default.fileExists(atPath: folder) ? folder : path
    }

    private static func holdsOtherCommits(_ branch: String, than head: String, in root: String) async -> Bool {
        guard await (try? line(["rev-parse", "--verify", "--quiet", "refs/heads/\(branch)"], in: root)) != nil else { return false }

        return await (try? line(["merge-base", "--is-ancestor", "refs/heads/\(branch)", head], in: root)) == nil
    }

    private static func replaceableState(of folder: String, main: String, head: String, branch: String) async -> (head: String, tree: String)? {
        guard let old = try? await state(of: folder) else { return nil }

        if await (try? line(["config", "--get", "branch.\(branch).berthMoved"], in: folder)) == "\(old.head) \(old.tree)" { return old }

        let isClean = await (try? line(["rev-parse", "HEAD^{tree}"], in: folder)) == old.tree
        let isBehind = await (try? line(["merge-base", "--is-ancestor", old.head, head], in: folder)) != nil
        return isClean && isBehind && folder != main ? old : nil
    }

    /// The commit checked out and the tree of every file that isn't ignored. The index stays as it is.
    private static func state(of root: String) async throws -> (head: String, tree: String) {
        guard let head = try? await line(["rev-parse", "--verify", "--quiet", "HEAD"], in: root) else { throw ReviewGitError.elsewhere(message: "The repository has no commits yet.") }

        let index = FileManager.default.temporaryDirectory.appending(path: "berth-index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: index) }
        try? await FileManager.default.copyItem(at: URL(filePath: line(["rev-parse", "--path-format=absolute", "--git-path", "index"], in: root)), to: index)
        let environment = ["GIT_INDEX_FILE": index.path]
        _ = try await line(["add", "--all"], in: root, environment: environment)
        return try await (head, line(["write-tree"], in: root, environment: environment))
    }

    private static func lay(_ ref: String, head: String, over old: (head: String, tree: String), in folder: String) async throws {
        _ = try await line(["read-tree", old.tree], in: folder)
        _ = try? await line(["update-index", "-q", "--refresh"], in: folder)
        do {
            // Refuses to touch a file that differs from the old tree
            _ = try await line(["read-tree", "-m", "-u", old.tree, ref], in: folder)
        } catch {
            _ = try? await line(["read-tree", "HEAD"], in: folder)
            throw error
        }
        if old.head != head { _ = try await line(["update-ref", "-m", "Moved from another Mac", "HEAD", head, old.head], in: folder) }
        _ = try await line(["read-tree", head], in: folder)
        _ = try? await line(["update-index", "-q", "--refresh"], in: folder)
    }

    private static func line(_ arguments: [String], in root: String, environment: [String: String] = [:]) async throws -> String {
        try await String(decoding: ReviewGit.git(arguments, in: root, environment: environment), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
