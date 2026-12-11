import BerthCore
import BerthUI
import GhosttyTerminal
import SwiftUI

struct SimulatorSidebar: View {
    @Environment(Store.self) private var store

    var body: some View {
        let model = store.simulator
        let session = store.sessionTab.map(BrowserModel.key(of:))
        let selected = session.flatMap { model.selectedDevice(for: $0) }
        let runtimes = Dictionary(grouping: model.devices, by: \.runtimeName)
        List {
            ForEach(runtimes.keys.sorted(by: >), id: \.self) { runtime in
                Section(runtime) {
                    ForEach(runtimes[runtime] ?? [], id: \.udid) { device in
                        SimulatorRow(model: model, device: device, session: session, isSelected: device.udid == selected?.udid)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if model.devices.isEmpty {
                ContentUnavailableView("No Simulators", systemImage: AppAction.showSimulator.symbol)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Text("Simulators")
                    .font(.headline)
                Spacer()
                Button("New Device", systemImage: "plus") {
                    guard let session else { return }

                    Task { await model.createDevice(for: session) }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("New Device")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .task { await model.refresh() }
        .accessibilityLabel("Simulators")
    }
}

private struct SimulatorRow: View {
    let model: SimulatorModel
    let device: SimulatorDevice
    let session: String?
    let isSelected: Bool
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let state = model.state(of: device)
        HStack(spacing: 8) {
            Image(systemName: device.name.hasPrefix("iPad") ? "ipad" : "iphone")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name)
                    .lineLimit(1)
                Text(state)
                    .font(.caption)
                    .foregroundStyle(device.isBooted ? Color.green : Color.secondary)
                    .lineLimit(1)
                Group {
                    if device.isBooted, !model.ownership.booted.contains(device.udid) {
                        Text("Started outside Berth")
                    }
                    if let ownerTitle {
                        Text(ownerTitle)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(theme.foreground.opacity(isSelected ? 0.1 : 0), in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .onTapGesture {
            guard let session else { return }

            model.pick(udid: device.udid, for: session)
        }
        .contextMenu {
            if let session {
                if device.isBooted {
                    Button("Shut Down") { Task { await model.shutdown(udid: device.udid) } }
                } else {
                    Button("Boot") { Task { await model.boot(udid: device.udid, for: session) } }
                }
                if model.ownership.canDelete(session: session, udid: device.udid) {
                    Button("Delete", role: .destructive) { Task { await model.delete(udid: device.udid, for: session) } }
                }
            }
        }
    }

    private var ownerTitle: String? {
        guard let owner = model.ownership.session(owning: device.udid) else { return nil }

        if let title = store.sessionsByID[owner]?.title { return title }
        guard let tab = store.tabs.first(where: { BrowserModel.key(of: $0) == owner || $0.id.uuidString == owner }) else { return nil }

        return tab.title(terminalTitle: tab.terminal.title, sessionTitle: store.sessionTitle(of: tab))
    }
}
