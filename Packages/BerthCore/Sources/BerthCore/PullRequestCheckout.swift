import Foundation

public struct PullRequestHead: Sendable, Equatable {
    public let branch: String
    public let owner: String?
    public let isCrossRepository: Bool

    public init(branch: String, owner: String?, isCrossRepository: Bool) {
        self.branch = branch
        self.owner = owner
        self.isCrossRepository = isCrossRepository
    }
}

public struct WorktreeEntry: Sendable, Equatable, Hashable {
    public let path: String
    public let branch: String?

    public init(path: String, branch: String?) {
        self.path = path
        self.branch = branch
    }
}

public struct CheckedOutWorktree: Sendable, Equatable {
    public let path: String
    public let behind: Int
    public let ahead: Int
}

public enum PullRequestCheckout {
    public struct Failure: Error, Equatable, Sendable {
        public let message: String
    }

    public static func viewArguments(repository: String, number: Int) -> [String] {
        ["pr", "view", String(number), "--repo", repository, "--json", "headRefName,headRepositoryOwner,isCrossRepository"]
    }

    public static func parseHead(_ output: Data) -> PullRequestHead? {
        struct Response: Decodable {
            struct Owner: Decodable {
                let login: String
            }

            let headRefName: String
            let headRepositoryOwner: Owner?
            let isCrossRepository: Bool
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: output), !response.headRefName.isEmpty else { return nil }

        return PullRequestHead(branch: response.headRefName, owner: response.headRepositoryOwner?.login, isCrossRepository: response.isCrossRepository)
    }

    public static func worktrunkArguments(root: String, number: Int) -> [String] {
        ["-C", root, "switch", "pr:\(number)", "--no-cd", "-y", "--format", "json"]
    }

    public static func parseWorktrunk(_ output: Data) -> String? {
        struct Response: Decodable {
            let path: String
        }
        return (try? JSONDecoder().decode(Response.self, from: output))?.path
    }

    public static func worktreePath(root: String, branch: String) -> String {
        let main = URL(filePath: root, directoryHint: .isDirectory).standardizedFileURL
        let folder = branch.replacing("/", with: "-").replacing("\\", with: "-")
        return main.deletingLastPathComponent().appending(path: "\(main.lastPathComponent).worktrees").appending(path: folder).path
    }

    static func worktrees(porcelain: String) -> [(path: String, branch: String?, head: String?)] {
        porcelain.components(separatedBy: "\n\n").compactMap { block in
            let lines = block.split(separator: "\n")
            guard let path = lines.first(where: { $0.hasPrefix("worktree ") }) else { return nil }

            let branch = lines.first { $0.hasPrefix("branch refs/heads/") }
            let head = lines.first { $0.hasPrefix("HEAD ") }
            return (String(path.dropFirst("worktree ".count)), branch.map { String($0.dropFirst("branch refs/heads/".count)) }, head.map { String($0.dropFirst("HEAD ".count)) })
        }
    }

    public static func worktrees(in root: String) async -> [WorktreeEntry] {
        let fingerprint = WorktreeListCache.fingerprint(of: root)
        if let fingerprint, let cached = await WorktreeListCache.shared.entries(in: root, fingerprint: fingerprint) { return cached }

        guard let listed = try? await listedWorktrees(in: root), let present = try? await MachineFiles.kinds(of: listed.map(\.path)) else { return [] }

        let entries = listed.filter { entry in present.contains { $0.path == entry.path } }.map { WorktreeEntry(path: $0.path, branch: $0.branch) }
        if let fingerprint { await WorktreeListCache.shared.store(entries, in: root, fingerprint: fingerprint) }
        return entries
    }

    private static func listedWorktrees(in root: String) async throws -> [(path: String, branch: String?, head: String?)] {
        let entries = try await worktrees(porcelain: line(["worktree", "list", "--porcelain"], in: root)).map { (path: MachinePath.placed($0.path, like: root), branch: $0.branch, head: $0.head) }
        // The main checkout comes first. A bare repository has no head.
        guard MachinePath.isElsewhere(root), let main = entries.first, main.head != nil else { return entries }

        RepositoryRoot.remember(Dictionary(entries.map { ($0.path, ($0.path, $0.path == main.path ? nil : main.path)) }) { first, _ in first })
        return entries
    }

    public static func checkedOutWorktree(branch: String, head: String, in root: String) async -> CheckedOutWorktree? {
        guard let listed = try? await listedWorktrees(in: root), let present = try? await MachineFiles.kinds(of: listed.map(\.path)) else { return nil }

        let entries = listed.filter { entry in present.contains { $0.path == entry.path } }
        guard let held = entries.first(where: { $0.branch == branch }) ?? entries.first(where: { $0.head == head }),
              let counts = try? await line(["rev-list", "--left-right", "--count", "\(head)...HEAD"], in: held.path).split(whereSeparator: \.isWhitespace).compactMap({ Int($0) }),
              counts.count == 2
        else { return nil }

        return CheckedOutWorktree(path: held.path, behind: counts[0], ahead: counts[1])
    }

    public static func prepare(root: String, number: Int, worktrunk: String) async throws -> String {
        let environment = ["PATH": "/opt/homebrew/bin:/usr/local/bin:" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin")]
        let output: Data
        do {
            output = try await ReviewGit.git(worktrunkArguments(root: root, number: number), in: root, timeout: 180, executable: worktrunk, environment: environment)
        } catch let ReviewGitError.git(_, message) {
            let lines = message.split(separator: "\n")
            let reason = lines.last { $0.hasPrefix("✗ ") }.map { String($0.dropFirst(2)) } ?? lines.last.map(String.init)
            throw Failure(message: ["Worktrunk couldn’t set up a worktree for PR #\(number).", reason].compactMap(\.self).joined(separator: " "))
        }

        guard let path = parseWorktrunk(output) else { throw Failure(message: "Worktrunk didn’t report a worktree path for PR #\(number).") }

        return path
    }

    public static func prepare(root: String, number: Int, head: PullRequestHead) async throws -> String {
        let sha: String
        do {
            _ = try await ReviewGit.git(["check-ref-format", "--branch", head.branch], in: root, timeout: 10)
            sha = try await FetchThrottle.shared.pullRequestHead(number, in: root, timeout: 120)
        } catch {
            throw failure("Couldn’t fetch PR #\(number) from origin", error)
        }

        do {
            let entries = try await listedWorktrees(in: root)
            let branch = try await localBranch(for: head, root: root, entries: entries)
            if let held = entries.first(where: { $0.branch == branch }) {
                guard try await !MachineFiles.kinds(of: [held.path]).isEmpty else {
                    throw Failure(message: "The worktree for \(branch) was removed from disk. Run git worktree prune in the repository, then try again.")
                }

                _ = try? await ReviewGit.git(["merge", "--ff-only", "--quiet", sha], in: held.path, timeout: 60)
                return held.path
            }

            let path = worktreePath(root: root, branch: branch)
            guard try await MachineFiles.kinds(of: [path]).isEmpty else {
                throw Failure(message: "\(MachinePath.display(path)) already exists and is not a worktree for \(branch).")
            }

            let exists = await (try? line(["rev-parse", "--verify", "--quiet", "refs/heads/\(branch)"], in: root)) != nil
            _ = try await ReviewGit.git(exists ? ["worktree", "add", path, branch] : ["worktree", "add", "-b", branch, path, sha], in: root, timeout: 120)
            if exists {
                _ = try? await ReviewGit.git(["merge", "--ff-only", "--quiet", sha], in: path, timeout: 60)
            } else if !head.isCrossRepository, await (try? ReviewGit.git(["fetch", "--no-write-fetch-head", "origin", branch], in: root, timeout: 60)) != nil {
                _ = try? await ReviewGit.git(["branch", "--set-upstream-to=origin/\(branch)", branch], in: path, timeout: 10)
            }
            if MachinePath.isElsewhere(path) { RepositoryRoot.remember([path: (path, entries.first?.path)]) }
            return path
        } catch let error as Failure {
            throw error
        } catch {
            throw failure("Couldn’t create the worktree for PR #\(number)", error)
        }
    }

    private static func localBranch(for head: PullRequestHead, root: String, entries: [(path: String, branch: String?, head: String?)]) async throws -> String {
        let own = URL(filePath: worktreePath(root: root, branch: head.branch)).resolvingSymlinksInPath().path
        let isOurs = entries.contains { $0.branch == head.branch && URL(filePath: $0.path).resolvingSymlinksInPath().path == own }
        guard head.isCrossRepository, let owner = head.owner, !isOurs,
              await (try? line(["rev-parse", "--verify", "--quiet", "refs/heads/\(head.branch)"], in: root)) != nil
        else { return head.branch }

        let prefixed = "\(owner)/\(head.branch)"
        _ = try await ReviewGit.git(["check-ref-format", "--branch", prefixed], in: root, timeout: 10)
        return prefixed
    }

    private static func line(_ arguments: [String], in root: String) async throws -> String {
        try await String(decoding: ReviewGit.git(arguments, in: root, timeout: 30), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func failure(_ summary: String, _ error: any Error) -> Failure {
        if case let ReviewGitError.elsewhere(message) = error { return Failure(message: "\(summary). \(message)") }
        guard case let ReviewGitError.git(_, message) = error, let first = message.split(separator: "\n").first else { return Failure(message: "\(summary).") }

        return Failure(message: "\(summary). \(first)")
    }
}
