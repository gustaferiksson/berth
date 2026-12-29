import Darwin
import Foundation

public enum ProcessShells {
    public static func running(under claude: Int32, session: String, transcript: URL? = nil, recorded known: Set<String> = []) -> [RemoteTask] {
        let tasks = shells(under: claude, session: session).map(\.task)
        let unknown = tasks.filter { !known.contains($0.id) }
        guard let transcript, let earliest = unknown.map(\.started).min() else { return tasks }

        let recorded = known.union(RecordedTasks.ids(in: unknown.map(\.id), transcript: transcript, since: earliest))
        return tasks.filter { recorded.contains($0.id) }
    }

    public struct Foreground: Codable, Equatable, Sendable {
        public let command: String
        public let started: Date

        public init(command: String, started: Date) {
            self.command = command
            self.started = started
        }
    }

    public static func foreground(under claude: Int32, session: String) -> Foreground? {
        guard session.wholeMatch(of: /[A-Za-z0-9_-]+/) != nil else { return nil }

        var children = [Int32](repeating: 0, count: 256)
        _ = proc_listchildpids(claude, &children, Int32(children.count * MemoryLayout<Int32>.stride))
        return children.filter { $0 > 0 }.compactMap { pid -> Foreground? in
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_status != UInt32(SZOMB), output(of: pid, session: session) == nil else { return nil }

            let words = arguments(of: pid)
            guard words.count >= 3, words.dropFirst().prefix(2).contains("-c"), let command = evalCommand(in: words[words.count - 1]) else { return nil }

            return Foreground(command: command, started: Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000))
        }.min { $0.started < $1.started }
    }

    // Claude Code wraps a foreground command as `... && eval '<command>' < /dev/null && pwd -P >| <file>`
    public static func evalCommand(in script: String) -> String? {
        guard let marker = script.range(of: "&& eval '", options: .backwards) else { return nil }

        var command = ""
        var rest = script[script.index(before: marker.upperBound)...]
        while rest.first == "'" {
            rest = rest.dropFirst()
            guard let close = rest.firstIndex(of: "'") else { return nil }

            command += rest[..<close]
            rest = rest[rest.index(after: close)...]
            if rest.hasPrefix("\\'") {
                command += "'"
                rest = rest.dropFirst(2)
            }
        }
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func stop(id: String, under claude: Int32, session: String) async -> Bool {
        guard let root = shells(under: claude, session: session).first(where: { $0.task.id == id })?.root else { return false }

        let pids = [root] + descendants(of: root).map(\.pid)
        for pid in pids { kill(pid, SIGTERM) }
        for _ in 0..<30 where pids.contains(where: isAlive) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        for pid in pids where isAlive(pid) { kill(pid, SIGKILL) }
        return true
    }

    private static func isAlive(_ pid: Int32) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size && info.pbi_status != UInt32(SZOMB)
    }

    private static func shells(under claude: Int32, session: String) -> [(task: RemoteTask, root: Int32)] {
        guard session.wholeMatch(of: /[A-Za-z0-9_-]+/) != nil else { return [] }

        let outputs = descendants(of: claude).compactMap { process -> (process: Process, output: String)? in
            output(of: process.pid, session: session).map { (process, $0) }
        }
        return Dictionary(grouping: outputs, by: \.output).compactMap { output, members -> (task: RemoteTask, root: Int32)? in
            let pids = Set(members.map(\.process.pid))
            let tops = members.map(\.process).filter { !pids.contains($0.parent) }
            guard let top = tops.min(by: { $0.started < $1.started }) else { return nil }

            let arguments = arguments(of: top.pid)
            let isWrapper = arguments.dropFirst().prefix(2).contains("-c")
            let worker = isWrapper ? members.map(\.process).filter { $0.parent == top.pid }.min { $0.pid < $1.pid } : nil
            let command = label(worker.map { self.arguments(of: $0.pid) } ?? arguments)
            guard !command.isEmpty else { return nil }

            let id = URL(filePath: output).deletingPathExtension().lastPathComponent
            return (RemoteTask(id: id, kind: RemoteTask.shell, title: command, started: top.started, command: command), top.pid)
        }.sorted { ($0.task.started, $0.task.id) < ($1.task.started, $1.task.id) }
    }

    private struct Process {
        let pid: Int32
        let parent: Int32
        let started: Date
    }

    private static func descendants(of root: Int32) -> [Process] {
        var found: [Process] = []
        var queue = [root]
        while !queue.isEmpty, found.count < 1024 {
            let parent = queue.removeFirst()
            var children = [Int32](repeating: 0, count: 256)
            _ = proc_listchildpids(parent, &children, Int32(children.count * MemoryLayout<Int32>.stride))
            for pid in children where pid > 0 {
                var info = proc_bsdinfo()
                let size = Int32(MemoryLayout<proc_bsdinfo>.size)
                guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_status != UInt32(SZOMB) else { continue }

                let started = Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000)
                found.append(Process(pid: pid, parent: parent, started: started))
                queue.append(pid)
            }
        }
        return found
    }

    private static func output(of pid: Int32, session: String) -> String? {
        var vnode = vnode_fdinfowithpath()
        let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
        guard proc_pidfdinfo(pid, 1, PROC_PIDFDVNODEPATHINFO, &vnode, size) == size, vnode.pvip.vip_vi.vi_type == Int32(VREG.rawValue) else { return nil }

        let path = withUnsafeBytes(of: vnode.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let parts = path.split(separator: "/")
        guard parts.count >= 3, parts.suffix(3).dropLast().elementsEqual([Substring(session), "tasks"]), path.hasSuffix(".output") else { return nil }

        return path
    }

    private static func arguments(of pid: Int32) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }

        var data = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &data, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }

        let count = data.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        let body = data.prefix(size).dropFirst(MemoryLayout<Int32>.size)
        guard count > 0, let terminator = body.firstIndex(of: 0) else { return [] }

        return body.dropFirst(terminator - body.startIndex + 1).drop { $0 == 0 }
            .split(separator: 0, maxSplits: Int(count), omittingEmptySubsequences: false)
            .prefix(Int(count)).map { String(decoding: $0, as: UTF8.self) }
    }

    private static func label(_ arguments: [String]) -> String {
        let words = arguments.map { $0.hasPrefix("/") ? URL(filePath: $0).lastPathComponent : $0 }
            .joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.count > 80 ? words.prefix(79) + "…" : words
    }
}
