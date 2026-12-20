import Foundation

public struct DelegateCalls: Equatable, Sendable {
    public private(set) var toolIDs: Set<String> = []
    public private(set) var delegateIDs: Set<String> = []

    public init() {}

    public mutating func record(_ entries: [RemoteEntry]) {
        toolIDs.formUnion(entries.filter { $0.kind == .toolUse && ToolKind(name: $0.name ?? "") == .delegate }.compactMap(\.toolID))
        delegateIDs.formUnion(entries.compactMap { entry in delegate(in: entry)?.delegateId })
    }

    func delegate(in entry: RemoteEntry) -> ControlDelegate? {
        guard entry.kind == .toolResult, let id = entry.toolID, toolIDs.contains(id) else { return nil }

        return ControlDelegate(resultText: entry.text)
    }
}

public extension [RemoteEntry] {
    func readingDelegateResults(calls: DelegateCalls, card: (ControlDelegate) -> String) -> [RemoteEntry] {
        map { entry in
            var readable = entry
            if let delegate = calls.delegate(in: entry) {
                readable.text = card(delegate)
            } else if entry.kind == .prompt, entry.text.hasPrefix(DelegatePolicy.resultOpenTag) {
                readable = RemoteEntry(id: entry.id, kind: .prompt, text: DelegatePolicy.readable(entry.text, called: calls.delegateIDs), name: RemoteEntry.delegateResultName, date: entry.date)
            }
            return readable
        }
    }
}
