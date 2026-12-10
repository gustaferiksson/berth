import Foundation

public extension [RemoteEntry] {
    func readingDelegateResults() -> [RemoteEntry] {
        map { entry in
            guard entry.kind == .prompt, entry.text.hasPrefix(DelegatePolicy.resultOpenTag) else { return entry }

            var readable = entry
            readable.text = DelegatePolicy.readable(entry.text)
            return readable
        }
    }
}
