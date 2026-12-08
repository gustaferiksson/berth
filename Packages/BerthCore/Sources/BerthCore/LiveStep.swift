import Foundation

public nonisolated struct LiveStep: Sendable {
    public private(set) var phrase: String?
    private var end: Int?
    private var open: [RemoteEntry] = []

    public init() {}

    public mutating func read(_ url: URL, using read: Harness.ReadTranscript) {
        guard let chunk = read(url, end, []) else { return }

        end = chunk.end
        if !chunk.isContinuation { open.removeAll() }

        for entry in chunk.entries {
            switch entry.kind {
            case .toolUse:
                let id = entry.toolID ?? entry.id
                open.removeAll { ($0.toolID ?? $0.id) == id }
                open.append(entry)

            case .toolResult:
                if let id = entry.toolID { open.removeAll { ($0.toolID ?? $0.id) == id } }

            case .prompt:
                open.removeAll()

            case .reply:
                break
            }
        }

        phrase = open.last.map { entry in
            let call = ToolCall(use: entry, result: nil)
            let text = "\(call.verb.present) \(call.subject)".trimmingCharacters(in: .whitespacesAndNewlines)
            return String(text.prefix(LiveActivityState.maxTitle))
        }
    }
}
