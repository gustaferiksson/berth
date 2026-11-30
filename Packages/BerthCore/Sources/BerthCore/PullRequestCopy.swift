import Foundation

public enum PullRequestCopyError: Error, Equatable {
    case invalidHead
    case missingCommit
    case failed(String)
}

public enum PullRequestCopy {
    public static let marker = ".berth-pr-copy"
    public static let maxCopies = 5
    public static let maxAge: TimeInterval = 7 * 24 * 3600
    private static let dependencyFolders = ["node_modules", "Pods", ".venv", "vendor"]

    public static func folder(for link: PullRequestLink, head: String, in cache: URL) -> URL {
        repositoryFolder(for: link, in: cache).appending(path: "\(link.number)-\(head.prefix(12))", directoryHint: .isDirectory)
    }

    public static func build(link: PullRequestLink, head: String, repositoryRoot: String, in cache: URL) async throws -> URL {
        try await Task.detached { try buildBlocking(link: link, head: head, repositoryRoot: repositoryRoot, cache: cache) }.value
    }

    public static func prune(in cache: URL, keeping kept: Set<URL> = [], finished: Set<PullRequestLink> = [], now: Date = .now) {
        let files = FileManager.default
        let finishedFolders = Set(finished.map { repositoryFolder(for: $0, in: cache).appending(path: "\($0.number)-", directoryHint: .notDirectory).path })
        let copies = entries(in: cache)
        let keptPaths = Set(kept.map { $0.resolvingSymlinksInPath().path })
        var survivors: [(url: URL, usedAt: Date)] = []
        for copy in copies {
            let isKept = keptPaths.contains(copy.url.resolvingSymlinksInPath().path)
            let isFinished = finishedFolders.contains { copy.url.path.hasPrefix($0) }
            let isSuperseded = copies.contains { other in
                other.url != copy.url && other.url.deletingLastPathComponent() == copy.url.deletingLastPathComponent()
                    && other.url.lastPathComponent.split(separator: "-").first == copy.url.lastPathComponent.split(separator: "-").first
                    && other.usedAt > copy.usedAt
            }
            if !isKept, isFinished || isSuperseded || now.timeIntervalSince(copy.usedAt) > maxAge {
                try? files.removeItem(at: copy.url)
            } else {
                survivors.append(copy)
            }
        }
        let ordered = survivors.sorted { ($0.usedAt, $0.url.path) > ($1.usedAt, $1.url.path) }
        for copy in ordered.dropFirst(maxCopies) where !keptPaths.contains(copy.url.resolvingSymlinksInPath().path) {
            try? files.removeItem(at: copy.url)
        }
        for folder in (try? files.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil)) ?? [] where (try? files.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? files.removeItem(at: folder)
        }
    }

    public static func totalSize(in cache: URL) -> Int {
        guard let walker = FileManager.default.enumerator(at: cache, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }

        return walker.compactMap { ($0 as? URL).flatMap { try? $0.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize } }.reduce(0, +)
    }

    public static func deleteAll(in cache: URL) {
        try? FileManager.default.removeItem(at: cache)
    }

    private static func repositoryFolder(for link: PullRequestLink, in cache: URL) -> URL {
        let name = link.repository.lowercased().map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" ? String($0) : "-" }.joined()
        return cache.appending(path: name.hasPrefix(".") ? "_" + name : name, directoryHint: .isDirectory)
    }

    private static func entries(in cache: URL) -> [(url: URL, usedAt: Date)] {
        let files = FileManager.default
        let folders = (try? files.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil)) ?? []
        return folders.flatMap { folder in
            ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).compactMap { copy -> (URL, Date)? in
                let usedAt = (try? files.attributesOfItem(atPath: copy.appending(path: marker).path)[.modificationDate] as? Date) ?? nil
                if let usedAt { return (copy, usedAt) }

                let modified = (try? files.attributesOfItem(atPath: copy.path)[.modificationDate] as? Date) ?? nil
                return copy.lastPathComponent.contains(".partial-") && Date.now.timeIntervalSince(modified ?? .now) < 3600 ? nil : (copy, .distantPast)
            }
        }
    }

    private static func buildBlocking(link: PullRequestLink, head: String, repositoryRoot: String, cache: URL) throws -> URL {
        guard [40, 64].contains(head.utf8.count), head.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw PullRequestCopyError.invalidHead }

        let files = FileManager.default
        let destination = folder(for: link, head: head, in: cache)
        let markerURL = destination.appending(path: marker)
        if files.fileExists(atPath: markerURL.path) {
            try? files.setAttributes([.modificationDate: Date.now], ofItemAtPath: markerURL.path)
            return destination
        }

        guard try run("/usr/bin/git", ["cat-file", "-e", "\(head)^{commit}"], in: repositoryRoot) else { throw PullRequestCopyError.missingCommit }

        try? files.removeItem(at: destination)
        let partial = destination.deletingLastPathComponent().appending(path: "\(destination.lastPathComponent).partial-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try files.createDirectory(at: partial, withIntermediateDirectories: true)
        do {
            try archive(head, from: repositoryRoot, into: partial)
            cloneDependencies(from: repositoryRoot, into: partial)
            try Data(head.utf8).write(to: partial.appending(path: marker))
            try files.moveItem(at: partial, to: destination)
        } catch {
            try? files.removeItem(at: partial)
            throw error
        }
        return destination
    }

    private static func archive(_ head: String, from root: String, into folder: URL) throws {
        let archive = Process()
        let extract = Process()
        let pipe = Pipe()
        let errors = Pipe()
        archive.executableURL = URL(filePath: "/usr/bin/git")
        archive.arguments = ["archive", "--format=tar", head]
        archive.currentDirectoryURL = URL(filePath: root, directoryHint: .isDirectory)
        archive.environment = ProcessInfo.processInfo.environment.merging(["GIT_TERMINAL_PROMPT": "0", "GIT_OPTIONAL_LOCKS": "0"]) { $1 }
        archive.standardOutput = pipe
        archive.standardError = errors
        extract.executableURL = URL(filePath: "/usr/bin/tar")
        extract.arguments = ["-x", "-f", "-", "-C", folder.path]
        extract.standardInput = pipe
        extract.standardError = FileHandle.nullDevice
        try archive.run()
        try extract.run()
        pipe.fileHandleForReading.closeFile()
        pipe.fileHandleForWriting.closeFile()
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        archive.waitUntilExit()
        extract.waitUntilExit()
        guard archive.terminationStatus == 0, extract.terminationStatus == 0 else { throw PullRequestCopyError.failed(message.isEmpty ? "git archive failed" : message) }
    }

    private static func cloneDependencies(from root: String, into folder: URL) {
        let files = FileManager.default
        let volume = { (url: URL) in try? url.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier }
        for name in dependencyFolders {
            let source = URL(filePath: root).appending(path: name, directoryHint: .isDirectory)
            let target = folder.appending(path: name, directoryHint: .isDirectory)
            guard files.fileExists(atPath: source.path), !files.fileExists(atPath: target.path), let sourceVolume = volume(source), let targetVolume = volume(folder), sourceVolume.isEqual(targetVolume) else { continue }

            if (try? run("/bin/cp", ["-c", "-R", source.path, target.path], in: root)) != true { try? files.removeItem(at: target) }
        }
    }

    private static func run(_ executable: String, _ arguments: [String], in directory: String) throws -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = URL(filePath: directory, directoryHint: .isDirectory)
        process.environment = ProcessInfo.processInfo.environment.merging(["GIT_TERMINAL_PROMPT": "0", "GIT_OPTIONAL_LOCKS": "0"]) { $1 }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
