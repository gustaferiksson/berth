import BerthCore
import CoreImage.CIFilterBuiltins
import SwiftUI

struct PairIPhoneSheet: View {
    let token: String

    @AppStorage("remotePairAddress") private var typedAddress = ""
    @State private var tailscale: TailscaleDetection.Result?
    @State private var isChoosingAddress = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let typed = typedAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let detected: String? = if case let .address(address) = tailscale { address } else { nil }
        let address = typed.isEmpty ? detected : typed

        VStack(spacing: 16) {
            Text("Pair iPhone")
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
                Text("Run this in Terminal, then open this again to see the code.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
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

        case .notInstalled:
            VStack(spacing: 8) {
                Text("Tailscale is not installed")
                    .font(.headline)
                Text("Install it to reach Berth from your phone.")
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
