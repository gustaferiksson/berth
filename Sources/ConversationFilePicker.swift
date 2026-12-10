import AppKit
import BerthCore
import Observation

@Observable
final class ConversationFilePicker: ConversationCompletionPicker {
    private static let limit = 30

    private(set) var query: String?
    private(set) var selectedPath: String?
    private(set) var matches: [String] = []
    @ObservationIgnored weak var field: ComposerTextView?
    @ObservationIgnored private var files: [String] = []
    @ObservationIgnored private var dismissedQuery: String?
    @ObservationIgnored private var matchTask: Task<Void, Never>?

    func setFiles(_ files: [String]) {
        self.files = files
        rematch()
    }

    func update(query: String?) {
        if let query, query == dismissedQuery { return }

        dismissedQuery = nil
        guard query != self.query else { return }

        self.query = query
        selectedPath = nil
        rematch()
    }

    func dismiss() -> Bool {
        guard let query else { return false }

        dismissedQuery = query
        self.query = nil
        selectedPath = nil
        matches = []
        return true
    }

    func move(by offset: Int) -> Bool {
        guard !matches.isEmpty else { return false }

        let current = matches.firstIndex { $0 == selectedPath } ?? 0
        selectedPath = matches[(current + offset + matches.count) % matches.count]
        return true
    }

    func accept() -> Bool {
        insert(matches.first { $0 == selectedPath } ?? matches.first)
    }

    func insert(_ path: String?) -> Bool {
        guard let path, let field, let completion = field.fileCompletion, completion.query == query else { return false }

        field.window?.makeFirstResponder(field)
        field.insertText(FileCompletion.insertion(for: path), replacementRange: completion.replacementRange)
        return true
    }

    private func rematch() {
        matchTask?.cancel()
        guard let query else {
            matches = []
            return
        }

        let files = files
        let typed = String(query.dropFirst())
        let limit = Self.limit
        matchTask = Task {
            let found = await Task.detached { FileCompletion.matching(typed, in: files, limit: limit) }.value
            guard !Task.isCancelled else { return }

            matches = found
        }
    }
}
