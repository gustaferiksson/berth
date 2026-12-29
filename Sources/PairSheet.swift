import BerthCore
import CoreImage.CIFilterBuiltins
import SwiftUI

struct PairSheet: View {
    enum Device {
        case iPhone, mac
    }

    let device: Device
    let token: String

    @AppStorage("remotePairAddress") private var typedAddress = ""
    @State private var tailscale: TailscaleDetection.Result?
    @State private var isChoosingAddress = false
    @State private var isServing = false
    @State private var serveFailure: String?
    @State private var hasCopied = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let typed = typedAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let detected: String? = if case let .address(address) = tailscale { address } else { nil }
        let address = typed.isEmpty ? detected : typed

        VStack(spacing: 16) {
            Text(device == .iPhone ? "Pair iPhone" : "Add This Mac to Another Mac")
                .font(.title2.bold())
            if let address {
                code(for: address)
            } else {
                tailscaleStatus
            }
            if isChoosingAddress || !typed.isEmpty {
                HStack {
                    TextField("Address", text: $typedAddress, prompt: Text(detected ?? "wss://mac.tailnet.ts.net"))
                        .autocorrectionDisabled()
                        .monospaced()
                    if !typed.isEmpty {
                        Button("Use Tailscale Address") { typedAddress = "" }
                    }
                }
            }
            HStack {
                if !isChoosingAddress, typed.isEmpty {
                    Button("Use a Different Address") { isChoosingAddress = true }
                        .buttonStyle(.link)
                        .controlSize(.small)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 400)
        .task { tailscale = await TailscaleDetection.detect(port: RemoteServer.port) }
    }

    @ViewBuilder
    private func code(for address: String) -> some View {
        switch RemotePairing.payload(address: address, token: token) {
        case let .success(payload) where device == .mac:
            Text("Copy the link, then paste it on your other Mac in Berth’s Settings, under Remote, with Add Mac. Anyone with this link can control this Mac, so don’t share it.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(hasCopied ? "Copied" : "Copy Link", systemImage: hasCopied ? "checkmark" : "link") {
                let item = NSPasteboardItem()
                item.setString(payload, forType: .string)
                // Clipboard managers leave out what carries this type.
                item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([item])
                hasCopied = true
            }

        case let .success(payload):
            if let image = Self.qrCode(payload) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 280, height: 280)
                    .accessibilityLabel("Pairing QR code")
                Text("Scan it with Berth Remote on your iPhone. Anyone who sees this code can control your sessions, so close this when you are done.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Text("Berth could not draw the QR code.")
                    .foregroundStyle(.red)
            }

        case let .failure(failure):
            Text(failure.description)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder private var tailscaleStatus: some View {
        switch tailscale {
        case .none, .address:
            ProgressView("Checking Tailscale")

        case .notServing:
            VStack(spacing: 8) {
                Text("Tailscale is not serving Berth")
                    .font(.headline)
                Text("This makes Berth reachable for your own devices on Tailscale, and for nobody else.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Turn On") {
                    isServing = true
                    Task {
                        serveFailure = await TailscaleDetection.serve(port: RemoteServer.port)
                        tailscale = await TailscaleDetection.detect(port: RemoteServer.port)
                        isServing = false
                    }
                }
                .disabled(isServing)
                if let serveFailure {
                    Text(serveFailure)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                Text(Self.serveCommand)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

        case .notInstalled:
            VStack(spacing: 8) {
                Text("Tailscale is not installed")
                    .font(.headline)
                Text("Install it to reach Berth from your other devices.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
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
}
