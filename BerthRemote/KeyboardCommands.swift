import SwiftUI

enum SessionListCommand {
    case newSession, search, refresh, selectPrevious, selectNext
}

enum ComposerCommand {
    case send, stop
}

// Views publish one stable object: a focused value that changes on render rebuilds the main menu inside layout, which froze the app for seconds.
@Observable
final class KeyboardTarget<Command: Hashable> {
    var available: Set<Command> = []
    var pressed: Command?
}

struct RemoteCommands: Commands {
    @FocusedValue(KeyboardTarget<SessionListCommand>.self) private var list
    @FocusedValue(KeyboardTarget<ComposerCommand>.self) private var composer

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Session", systemImage: "plus", action: { list?.pressed = .newSession })
                .keyboardShortcut("n")
                .disabled(list?.available.contains(.newSession) != true)
        }
        CommandMenu("Session") {
            Button("Send Message", systemImage: "arrow.up", action: { composer?.pressed = .send })
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(composer?.available.contains(.send) != true)
            Button("Stop", systemImage: "stop.fill", action: { composer?.pressed = .stop })
                .keyboardShortcut(".")
                .disabled(composer?.available.contains(.stop) != true)
            Divider()
            Button("Previous Session", systemImage: "chevron.up", action: { list?.pressed = .selectPrevious })
                .keyboardShortcut("[")
                .disabled(list == nil)
            Button("Next Session", systemImage: "chevron.down", action: { list?.pressed = .selectNext })
                .keyboardShortcut("]")
                .disabled(list == nil)
            Divider()
            Button("Search Sessions", systemImage: "magnifyingglass", action: { list?.pressed = .search })
                .keyboardShortcut("f")
                .disabled(list == nil)
            Button("Refresh Sessions", systemImage: "arrow.clockwise", action: { list?.pressed = .refresh })
                .keyboardShortcut("r")
                .disabled(list == nil)
        }
    }
}
