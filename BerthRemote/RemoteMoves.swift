import SwiftUI

struct RemoteMove {
    let target: RemoteClient
    let asked: RemoteClient
}

extension RemoteMacs {
    /// One of the two Macs has to know the other, and that one does the move.
    func moveTargets(for sessionID: String) -> [RemoteClient] {
        guard moving[sessionID] == nil, let owner = client(for: sessionID), owner.state == .connected else { return [] }

        return clients.filter { client in
            client !== owner && client.state == .connected && (owner.moveMacs.contains { $0.host == client.mac.url.host() } || client.moveMacs.contains { $0.host == owner.mac.url.host() })
        }
    }

    func move(_ sessionID: String, to target: RemoteClient) {
        guard let owner = client(for: sessionID) else { return }

        let known = owner.moveMacs.first { $0.host == target.mac.url.host() }
        let asked = known == nil ? target : owner
        if asked.send(.moveSession(sessionID: sessionID, to: known?.name)) { moving[sessionID] = RemoteMove(target: target, asked: asked) }
    }

    func finishMove(of sessionID: String, as newID: String?) {
        guard let move = moving.removeValue(forKey: sessionID), let newID, clients.contains(where: { $0.subscribedSessionID == sessionID }) else { return }

        opened(newID, on: move.target)
    }
}

struct MoveButtons: View {
    @Environment(RemoteMacs.self) private var macs
    let sessionID: String
    @Binding var target: RemoteClient?

    var body: some View {
        ForEach(macs.moveTargets(for: sessionID), id: \.mac.id) { mac in
            Button("Move to \(mac.mac.name)…", systemImage: "desktopcomputer.and.arrow.down") { target = mac }
        }
    }
}

struct MoveConfirmation: ViewModifier {
    @Environment(RemoteMacs.self) private var macs
    let sessionID: String
    @Binding var target: RemoteClient?

    func body(content: Content) -> some View {
        content.alert("Move this session to \(target?.mac.name ?? "another Mac")?", isPresented: Binding { target != nil } set: { if !$0 { target = nil } }, presenting: target) { target in
            Button("Cancel", role: .cancel) {}
            Button("Move") { macs.move(sessionID, to: target) }
        } message: { _ in
            Text("The conversation goes along with its branch and uncommitted changes. Ignored files such as .env stay behind. Running servers and background tasks stop.")
        }
    }
}
