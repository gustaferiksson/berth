import BerthCore
import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers

struct RemoteSettings: View {
    @AppStorage(RemoteServer.enabledKey) private var isRemoteEnabled = false
    @AppStorage(RemoteServer.tokenKey) private var remoteToken = ""
    @AppStorage(RemotePush.keyPathKey) private var pushKeyPath = ""
    @AppStorage(RemotePush.keyIDKey) private var pushKeyID = ""
    @AppStorage(RemotePush.teamIDKey) private var pushTeamID = ""
    @State private var isTokenShown = false
    @State private var isChoosingPushKey = false
    @State private var pushTestResult: String?
    @AppStorage("remotePairAddress") private var pairAddress = ""
    @State private var isPairing = Self.startsPairing
    @State private var tailscale: TailscaleDetection.Result?
    @Environment(Store.self) private var store

    var body: some View {
        Form {
            Section {
                Toggle("Allow remote control", isOn: $isRemoteEnabled)
                if isRemoteEnabled {
                    LabeledContent("Token") {
                        Text(isTokenShown ? remoteToken : String(repeating: "•", count: 16))
                            .font(.body.monospaced())
                            .textSelection(.enabled)
                        Button(isTokenShown ? "Hide Token" : "Show Token", systemImage: isTokenShown ? "eye.slash" : "eye") { isTokenShown.toggle() }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                    Button("Pair iPhone", systemImage: "qrcode") { isPairing.toggle() }
                    Button("Regenerate Token") { remoteToken = Data((0..<24).map { _ in UInt8.random(in: .min ... .max) }).base64EncodedString() }
                    if let failure = store.remote.failure {
                        Text(failure)
                            .foregroundStyle(.red)
                    }
                }
                if isRemoteEnabled, isPairing {
                    pairing
                }
            } header: {
                Text("Remote Control")
            } footer: {
                Text("Experimental. Listens on 127.0.0.1:\(String(RemoteServer.port)) only. To reach it from your phone, run `tailscale serve --bg \(String(RemoteServer.port))` and connect Berth Remote to wss://<this Mac>.<tailnet>.ts.net with the token. Regenerating the token disconnects every phone.")
            }
            if isRemoteEnabled {
                Section {
                    LabeledContent("Key File") {
                        Text(pushKeyPath.isEmpty ? "None" : URL(filePath: pushKeyPath).lastPathComponent)
                            .foregroundStyle(.secondary)
                        Button("Choose") { isChoosingPushKey = true }
                    }
                    TextField("Key ID", text: $pushKeyID)
                    TextField("Team ID", text: $pushTeamID)
                    HStack {
                        Button("Send Test Notification") {
                            Task { pushTestResult = await store.remote.push.sendTest() }
                        }
                        if let pushTestResult {
                            Text(pushTestResult)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Push Notifications")
                } footer: {
                    Text("Needs an APNs auth key (.p8) from the Apple developer portal. The key stays on this Mac, only its location is stored. \(store.remote.push.devices.count) registered \(store.remote.push.devices.count == 1 ? "phone" : "phones"). Notifications carry the session title and status, never transcript text.")
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: isRemoteEnabled ? (isPairing ? 900 : 600) : 280)
        .fileImporter(isPresented: $isChoosingPushKey, allowedContentTypes: [.data]) { result in
            if case let .success(url) = result { pushKeyPath = url.path }
        }
        .onChange(of: isRemoteEnabled) {
            if remoteToken.isEmpty { remoteToken = Data((0..<24).map { _ in UInt8.random(in: .min ... .max) }).base64EncodedString() }
            store.remote.update()
        }
        .onChange(of: remoteToken) {
            isPairing = false
            store.remote.update()
        }
        .task(id: isRemoteEnabled) {
            guard isRemoteEnabled else { return }

            tailscale = await TailscaleDetection.detect(port: RemoteServer.port)
        }
        .onDisappear { isPairing = false }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in isPairing = false }
    }

    @ViewBuilder private var pairing: some View {
        let detected: String? = if case let .address(address) = tailscale { address } else { nil }
        TextField("Address", text: $pairAddress, prompt: Text(detected ?? "wss://mac.tailnet.ts.net"))
            .autocorrectionDisabled()
            .monospaced()
        let address = pairAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        if let payload = RemotePairing.payload(address: address.isEmpty ? detected ?? "" : address, token: remoteToken) {
            if let code = Self.qrCode(payload) {
                Image(nsImage: code)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 220, height: 220)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Pairing QR code")
                Text("Scan it with Berth Remote on your iPhone. Anyone who sees this code can control your sessions, so hide it when you are done.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Berth could not draw the QR code.")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        } else {
            Text("Enter the wss:// address from tailscale serve to show the code.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        if pairAddress.isEmpty, detected != nil {
            Text("Using the address Tailscale serves Berth on. Type another to replace it.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        if tailscale == .notServing {
            LabeledContent("Tailscale is not serving Berth") {
                Text(Self.serveCommand)
                    .monospaced()
                    .textSelection(.enabled)
                Button("Copy", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Self.serveCommand, forType: .string)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            }
        }
        if tailscale == .notInstalled {
            Text("Tailscale is not installed. Install it to reach Berth from your phone.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private static let serveCommand = "tailscale serve --bg \(String(RemoteServer.port))"

    private static func qrCode(_ payload: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)), let bitmap = CIContext().createCGImage(output, from: output.extent) else { return nil }

        return NSImage(cgImage: bitmap, size: output.extent.size)
    }

    private static var startsPairing: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "snapshotPairShown")
        #else
        false
        #endif
    }
}
