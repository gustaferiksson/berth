import Foundation

public struct LiveSession: Sendable, Hashable, Codable {
    public enum Activity: Sendable, Hashable {
        case working
        case shell
        case needsInput(String?)
        case idle
    }

    public let pid: Int32
    public let sessionId: String
    public let cwd: String
    public let kind: String?
    public let jobId: String?
    public let status: String?
    public let waitingFor: String?
    public let statusUpdatedAt: Double?
    public let startedAt: Double?
    public let observesWaiting: Bool?
    public let version: String?
    public let procStart: String?
    public var isCompacting = false
    public var turnError: String?
    public var question: String?

    private enum CodingKeys: String, CodingKey {
        case pid, sessionId, cwd, kind, jobId, status, waitingFor, statusUpdatedAt, startedAt, observesWaiting, version, procStart, turnError, question
    }

    public init(pid: Int32, sessionId: String, cwd: String, kind: String? = nil, jobId: String? = nil, status: String? = nil, waitingFor: String? = nil, statusUpdatedAt: Double? = nil, startedAt: Double? = nil, observesWaiting: Bool? = nil, version: String? = nil, procStart: String? = nil, turnError: String? = nil, question: String? = nil) {
        self.pid = pid
        self.sessionId = sessionId
        self.cwd = cwd
        self.kind = kind
        self.jobId = jobId
        self.status = status
        self.waitingFor = waitingFor
        self.statusUpdatedAt = statusUpdatedAt
        self.startedAt = startedAt
        self.observesWaiting = observesWaiting
        self.version = version
        self.procStart = procStart
        self.turnError = turnError
        self.question = question
    }

    /// Why a session needs you although its turn has ended.
    public var needsYouReason: String? { turnError ?? question }

    public var reportsWaiting: Bool { observesWaiting ?? true }

    public var activity: Activity {
        if status == "busy" { return .working }
        if status == "shell" { return .shell }
        if status == "waiting" { return .needsInput(waitingFor) }
        return .idle
    }

    public var attachID: String? {
        kind == "bg" ? jobId : nil
    }

    private static let procStartFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return formatter
    }()

    static func parseProcStart(_ procStart: String) -> Date? {
        procStartFormatter.date(from: procStart.split(separator: " ").joined(separator: " "))
    }

    public var isOwnedByRunningProcess: Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard let procStart, let started = Self.parseProcStart(procStart),
              sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return true }

        return abs(Double(info.kp_proc.p_starttime.tv_sec) - started.timeIntervalSince1970) <= 2
    }

    public static func load(from directory: URL, isAlive: (Int32) -> Bool) -> [Self] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        let sessions = files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(Self.self, from: Data(contentsOf: $0)) }
        return newestPerSession(sessions.filter { isAlive($0.pid) && $0.isOwnedByRunningProcess })
    }

    static func newestPerSession(_ sessions: [Self]) -> [Self] {
        Dictionary(grouping: sessions, by: \.sessionId).values.compactMap { group in
            group.max { ($0.statusUpdatedAt ?? 0) < ($1.statusUpdatedAt ?? 0) }
        }
    }
}
