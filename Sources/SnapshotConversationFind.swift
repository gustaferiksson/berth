#if DEBUG
import AppKit

extension Snapshot {
    static func driveConversationFind(_ query: String, store: Store, save: (String) -> Void) async {
        let available = AppAction.findInTerminal.isAvailable(in: store)
        AppAction.findInTerminal.perform(on: store)
        print("find: Cmd+F available \(available), bar \(store.conversationFind != nil), terminal search \(store.terminalSearch != nil)")
        store.conversationFind?.query = query
        try? await Task.sleep(for: .seconds(2))
        func report(_ label: String) {
            let find = store.conversationFind
            print("find: \(label) \(find?.selected.map { $0 + 1 } ?? 0) of \(find?.total ?? 0), steps \(find?.steps ?? -1)")
        }
        report("typed")
        save(".find.png")

        store.stepConversationFind(backwards: false)
        try? await Task.sleep(for: .seconds(2))
        report("next")
        save(".find-next.png")

        store.stepConversationFind(backwards: true)
        store.stepConversationFind(backwards: true)
        try? await Task.sleep(for: .seconds(2))
        report("previous twice")
        save(".find-wrapped.png")

        store.closeConversationFind()
        try? await Task.sleep(for: .seconds(1))
        print("find: closed, bar \(store.conversationFind != nil)")
        save(".find-closed.png")
    }
}
#endif
