import Combine
import GhosttyTerminal
import Observation

@Observable
final class TerminalLabel {
    private(set) var title = ""
    private(set) var workingDirectory: String?
    @ObservationIgnored private var subscriptions: [AnyCancellable] = []

    init(_ terminal: TerminalViewState) {
        subscriptions = [
            terminal.$title.removeDuplicates().sink { [weak self] in self?.title = $0 },
            terminal.$workingDirectory.removeDuplicates().sink { [weak self] in self?.workingDirectory = $0 },
        ]
    }
}
