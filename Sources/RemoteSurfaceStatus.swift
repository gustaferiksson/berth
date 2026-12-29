import BerthUI
import SwiftUI

struct RemoteSurfaceStatus: View {
    let remote: RemoteSurface
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let name = remote.connection.machine.name
        if let problem = remote.problem {
            unavailable("Can’t Open This on \(name)", detail: problem)
        } else if case let .refused(reason) = remote.connection.state {
            unavailable("Not Connected to \(name)", detail: reason)
        } else if remote.connection.state != .connected {
            banner("Reconnecting to \(name)")
        } else if let copying = remote.copying {
            banner("Copying \(copying) to \(name)")
        }
    }

    private func unavailable(_ title: String, detail: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: "desktopcomputer")
        } description: {
            Text(detail)
        } actions: {
            Button("Try Again") {
                if remote.connection.state == .connected { remote.reopen() } else { remote.connection.connect() }
            }
        }
        .background(theme.background)
    }

    private func banner(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text(text)
                .lineLimit(1)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .capsule)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
    }
}
