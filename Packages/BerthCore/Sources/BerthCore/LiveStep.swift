import Foundation

public nonisolated struct LiveStep: Sendable {
    static let maxChars = 40

    public private(set) var phrase: String?
    private var end: Int?
    private var open: [RemoteEntry] = []
    private var lastStep: RemoteEntry?

    public var openCall: RemoteEntry? { open.last }

    public init() {}

    public init(entries: [RemoteEntry]) {
        apply(entries)
    }

    public mutating func read(_ url: URL, using read: Harness.ReadTranscript) {
        guard let chunk = read(url, end, []) else { return }

        end = chunk.end
        if !chunk.isContinuation {
            open.removeAll()
            lastStep = nil
        }
        apply(chunk.entries)
    }

    private mutating func apply(_ entries: [RemoteEntry]) {
        for entry in entries {
            switch entry.kind {
            case .toolUse:
                let id = entry.toolID ?? entry.id
                open.removeAll { ($0.toolID ?? $0.id) == id }
                open.append(entry)
                if !BackgroundWait.isWait(entry), entry.toolID?.hasPrefix("repl") != true { lastStep = entry }

            case .toolResult:
                if let id = entry.toolID { open.removeAll { ($0.toolID ?? $0.id) == id } }

            case .prompt:
                open.removeAll()
                lastStep = nil

            case .reply:
                break
            }
        }

        phrase = open.last.flatMap { BackgroundWait.isWait($0) ? lastStep : $0 }.map(Self.phrase)
    }

    private static func phrase(for entry: RemoteEntry) -> String {
        let call = ToolCall(use: entry, result: nil)
        let description = entry.detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let text: String
        switch call.kind {
        case .read, .edit:
            text = [call.verb.present, entry.filePath.map { URL(filePath: $0).lastPathComponent }].compactMap(\.self).joined(separator: " ")

        case .command where !description.isEmpty, .agent where !description.isEmpty, .script where !description.isEmpty, .other where !description.isEmpty:
            text = description

        case .command:
            let program = entry.command?.split(whereSeparator: \.isWhitespace).first { !$0.contains("=") }
            text = [call.verb.present, program.map { URL(filePath: String($0)).lastPathComponent }].compactMap(\.self).joined(separator: " ")

        case .other:
            text = "\(call.verb.present) \(call.subject)"

        default:
            text = call.verb.present
        }
        return String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxChars))
    }
}
