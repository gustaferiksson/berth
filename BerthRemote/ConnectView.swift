import SwiftUI

struct ConnectView: View {
    var isSheet = false

    @Environment(RemoteMacs.self) private var macs
    @Environment(UpdateCheck.self) private var updates
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var token = ""
    @State private var isScanning = false
    @State private var isConnecting = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("wss://mac.tailnet.ts.net", text: $address)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .monospaced()
                    SecureField("Token", text: $token)
                    Button("Scan QR Code", systemImage: "qrcode.viewfinder") { isScanning = true }
                } footer: {
                    Text("Turn on Remote in Berth’s Remote settings, expose it with tailscale serve and enter its wss:// address.")
                }
                Section {
                    Button(isConnecting ? "Connecting…" : "Connect", action: connect)
                        .disabled(RemoteClient.url(from: address) == nil || token.isEmpty || isConnecting)
                }
                if let failure {
                    Section {
                        Text(failure)
                            .foregroundStyle(.red)
                    }
                }
                if !isSheet, let version = updates.available {
                    Section {
                        Link(destination: UpdateCheck.installURL) {
                            Label("Install Berth Remote \(version)", systemImage: "arrow.down.circle")
                        }
                    }
                }
            }
            .navigationTitle(isSheet ? "Add Mac" : "Berth Remote")
            .navigationBarTitleDisplayMode(isSheet ? .inline : .automatic)
            .toolbar {
                if isSheet {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .keyboardShortcut(.cancelAction)
                    }
                }
            }
            .onAppear {
                guard !isSheet, let client = macs.clients.first else { return }

                address = client.mac.url.absoluteString
                token = client.savedToken ?? ""
                if case let .disconnected(reason) = client.state { failure = reason }
            }
            .sheet(isPresented: $isScanning) { PairingScanner(onScan: { pair(payload: $0) }) }
            #if DEBUG
            .task {
                guard let payload = UserDefaults.standard.string(forKey: "snapshotPairPayload") else { return }

                pair(payload: payload)
            }
            #endif
        }
    }

    private func pair(payload: String) {
        guard let pairing = RemotePairing.parse(payload), let url = RemoteClient.url(from: pairing.url.absoluteString) else {
            failure = "That isn’t a Berth Remote pairing code."
            return
        }

        address = url.absoluteString
        token = pairing.token
        connect()
    }

    private func connect() {
        guard let url = RemoteClient.url(from: address), !isConnecting else { return }

        isConnecting = true
        failure = nil
        Task {
            failure = await macs.add(url, token: token)
            isConnecting = false
            if isSheet, failure == nil { dismiss() }
        }
    }
}
