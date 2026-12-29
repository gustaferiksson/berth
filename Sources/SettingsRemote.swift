import BerthCore
import SwiftUI
import UniformTypeIdentifiers

struct RemoteSettings: View {
    let page: SettingsTab
    @AppStorage(RemoteServer.enabledKey) private var isRemoteEnabled = false
    @AppStorage(RemoteTerminals.enabledKey) private var sharesTerminals = false
    @AppStorage(RemoteServer.tokenKey) private var remoteToken = ""
    @AppStorage(RemotePush.keyPathKey) private var pushKeyPath = ""
    @AppStorage(RemotePush.keyIDKey) private var pushKeyID = ""
    @AppStorage(RemotePush.teamIDKey) private var pushTeamID = ""
    @State private var isTokenShown = false
    @State private var isChoosingPushKey = false
    @State private var pushTestResult: String?
    @State private var isPairing = Self.shownSheet == "YES"
    @State private var isLinkingMac = Self.shownSheet == "mac"
    @State private var isAddingMac = Self.shownSheet == "add"
    @State private var removedMac: Machine?
    @Environment(Store.self) private var store

    var body: some View {
        let phones = store.remote.push.devices.count
        let footers = [
            SettingID.remoteEnabled: Text("Listens on 127.0.0.1:\(String(RemoteServer.port)) only. To reach it from your phone, run `tailscale serve --bg \(String(RemoteServer.port))` and connect Berth Remote to wss://<this Mac>.<tailnet>.ts.net with the token."),
            .remotePushKeyFile: Text("\(phones) registered \(phones == 1 ? "phone" : "phones")."),
        ]
        SettingsForm(page: page, hidden: store.machines.connections.isEmpty ? [.otherMacs] : [], footers: footers, values: [.pushNotifications: pushKeyPath.isEmpty ? "Off" : "On"]) { id in
            row(id)
                .disabled(![.remoteEnabled, .otherMacs, .addMac].contains(id) && !isRemoteEnabled)
        }
        .sheet(isPresented: $isPairing) { PairSheet(device: .iPhone, token: remoteToken) }
        .sheet(isPresented: $isLinkingMac) { PairSheet(device: .mac, token: remoteToken) }
        .sheet(isPresented: $isAddingMac) { AddMacSheet() }
        .confirmationDialog("Remove “\(removedMac?.name ?? "")”?", isPresented: Binding(get: { removedMac != nil }, set: { if !$0 { removedMac = nil } }), presenting: removedMac) { machine in
            Button("Remove", role: .destructive) { store.machines.remove(machine.id) }
        } message: { _ in
            Text("Its sessions keep running there and no longer show on this Mac.")
        }
        .fileImporter(isPresented: $isChoosingPushKey, allowedContentTypes: [.data]) { result in
            guard case let .success(url) = result else { return }

            pushKeyPath = url.path
            let name = url.deletingPathExtension().lastPathComponent
            if url.pathExtension == "p8", name.hasPrefix("AuthKey_"), name.count == 18 { pushKeyID = String(name.dropFirst(8)) }
            if pushTeamID.isEmpty, let team = CodeSigningTeam.current { pushTeamID = team }
        }
        .onChange(of: isRemoteEnabled) {
            if remoteToken.isEmpty { remoteToken = Data((0..<24).map { _ in UInt8.random(in: .min ... .max) }).base64EncodedString() }
            store.remote.update()
        }
        .onChange(of: remoteToken) {
            isPairing = false
            store.remote.update()
        }
        .onDisappear { isPairing = false }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            if (notification.object as? NSWindow)?.identifier?.rawValue.contains("Settings") == true { isPairing = false }
        }
    }

    @ViewBuilder
    private func row(_ id: SettingID) -> some View {
        if id == .remoteEnabled {
            Toggle(isOn: $isRemoteEnabled) { SettingLabel(id) }
                .settingRow(id, key: RemoteServer.enabledKey)
            if let failure = store.remote.failure {
                Text(failure)
                    .foregroundStyle(.red)
            }
        } else if id == .remoteTerminals {
            Toggle(isOn: $sharesTerminals) { SettingLabel(id) }
                .settingRow(id, key: RemoteTerminals.enabledKey)
        } else if id == .copyMacLink {
            Button(SettingsIndex.entry(id).title, systemImage: "link") {
                sharesTerminals = true
                isLinkingMac = true
            }
            .settingRow(id)
        } else if id == .otherMacs {
            ForEach(store.machines.connections) { connection in
                LabeledContent {
                    Button("Remove…") { removedMac = connection.machine }
                } label: {
                    Text(connection.machine.name)
                    switch connection.state {
                    case .connected: Text("Connected")
                    case .connecting: Text("Connecting")
                    case .unreachable: Text("Not reachable. Check that it is awake, on Tailscale and has Berth open.")
                    case let .refused(reason): Text(reason).foregroundStyle(.red)
                    }
                }
                .settingRow(connection.id == store.machines.connections.first?.id ? id : nil, key: Machine.storageKey)
            }
        } else if id == .addMac {
            Button(SettingsIndex.entry(id).title + "…") { isAddingMac = true }
                .settingRow(id)
        } else if id == .remoteToken {
            LabeledContent {
                Text(isTokenShown ? remoteToken : String(repeating: "•", count: 16))
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                Button(isTokenShown ? "Hide Token" : "Show Token", systemImage: isTokenShown ? "eye.slash" : "eye") { isTokenShown.toggle() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            } label: {
                SettingLabel(id)
            }
            .settingRow(id, key: RemoteServer.tokenKey)
        } else if id == .pairIPhone {
            Button(SettingsIndex.entry(id).title, systemImage: "qrcode") { isPairing = true }
                .settingRow(id)
        } else if id == .regenerateRemoteToken {
            Button(SettingsIndex.entry(id).title) { remoteToken = Data((0..<24).map { _ in UInt8.random(in: .min ... .max) }).base64EncodedString() }
                .settingRow(id)
        } else if id == .remotePushKeyFile {
            LabeledContent {
                Text(pushKeyPath.isEmpty ? "None" : URL(filePath: pushKeyPath).lastPathComponent)
                    .foregroundStyle(.secondary)
                Button("Choose") { isChoosingPushKey = true }
            } label: {
                SettingLabel(id)
            }
            .settingRow(id, key: RemotePush.keyPathKey)
        } else if id == .remotePushKeyID {
            TextField(SettingsIndex.entry(id).title, text: $pushKeyID)
                .settingRow(id, key: RemotePush.keyIDKey)
        } else if id == .remotePushTeamID {
            TextField(SettingsIndex.entry(id).title, text: $pushTeamID)
                .settingRow(id, key: RemotePush.teamIDKey)
        } else if id == .sendTestNotification {
            HStack {
                Button(SettingsIndex.entry(id).title) {
                    Task { pushTestResult = await store.remote.push.sendTest() }
                }
                if let pushTestResult {
                    Text(pushTestResult)
                        .foregroundStyle(.secondary)
                }
            }
            .settingRow(id)
        }
    }

    private static var shownSheet: String? {
        #if DEBUG
        UserDefaults.standard.string(forKey: "snapshotPairShown")
        #else
        nil
        #endif
    }
}
