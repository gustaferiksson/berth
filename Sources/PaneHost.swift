import BerthCore
import BerthUI
import Combine
import GhosttyTerminal
import SwiftUI

enum SessionPane: String, CaseIterable {
    case changes, files, browser, terminal, tasks, simulator

    var title: String {
        rawValue.capitalized
    }

    var action: AppAction {
        switch self {
        case .changes: .showChangesPane
        case .files: .showFilesPane
        case .browser: .showBrowser
        case .terminal: .switchTerminal
        case .tasks: .showTasksPane
        case .simulator: .showSimulator
        }
    }
}

struct PaneHost: View {
    let store: Store

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let isTerminal = store.sessionPane == .terminal
        ZStack {
            ReviewDiffColumn(store: store, isFiles: store.sessionPane == .files)
                .opacity(store.sessionPane == .changes || store.sessionPane == .files ? 1 : 0)
                .allowsHitTesting(store.sessionPane == .changes || store.sessionPane == .files)
            VStack(spacing: 0) {
                if let terminal = store.sessionTab.flatMap({ store.paneTerminal(of: $0.id) }) {
                    TerminalPathBar(tab: terminal)
                }
                Divider()
                Color.clear
            }
            .background(store.theme.background ?? Color(nsColor: .textBackgroundColor))
            .overlay { CardBorder() }
            .opacity(isTerminal ? 1 : 0)
            if store.sessionPane == .browser { BrowserPane(store: store) }
            if store.sessionPane == .tasks, !store.isHarborShown { BackgroundTaskPane(store: store) }
            if store.sessionPane == .simulator, store.shownPane == .simulator {
                SimulatorPane(store: store)
                    // swiftlint:disable:next rekeyed_subtree - changes only between Macs, and the screen view keeps the frame sink it was made with
                    .id(ObjectIdentifier(store.simulator))
            }
        }
        .hotReloadable()
        .environment(store)
        .environment(\.openURL, store.linkOpeningAction)
        .environment(\.ghosttyTheme, store.theme)
    }
}

private struct TerminalPathBar: View {
    static let height = 22.0

    let tab: Tab
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            Text(MachinePath.display(tab.folder))
                .truncationMode(.head)
            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .semibold))
                .accessibilityHidden(true)
            Image(systemName: "apple.terminal")
                .accessibilityHidden(true)
            Text(tab.title(terminalTitle: tab.label.title, sessionTitle: nil))
                .foregroundStyle(theme.foreground)
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(theme.foreground.opacity(0.6))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: Self.height)
    }
}

struct SessionPanel: View {
    static let idealWidth = 272.0

    @Environment(Store.self) private var store

    var body: some View {
        switch store.sessionPane {
        case .terminal: TerminalList()
        case .files: FilesPanel()
        case .tasks: BackgroundTaskSidebar(store: store)
        case .simulator: SimulatorSidebar()
        case .changes, .browser: ReviewPanel()
        }
    }
}

struct ModeSwitcher: View {
    let store: Store
    let isSimulatorEnabled: Bool
    private let modes: [SessionPane]

    init(store: Store, isReviewEnabled: Bool, isSimulatorEnabled: Bool) {
        self.store = store
        self.isSimulatorEnabled = isSimulatorEnabled
        modes = SessionPane.allCases.filter { mode in
            switch mode {
            case .changes, .files: isReviewEnabled
            case .browser, .terminal, .tasks: true
            case .simulator: isSimulatorEnabled && store.simulator.hasSimctl
            }
        }
    }

    var minimumWidth: CGFloat { CGFloat(modes.count) * 36 }

    var body: some View {
        ModeSegments(modes: modes, selected: store.shownPane, choose: store.selectPane)
            .frame(minWidth: minimumWidth, minHeight: 24)
            .fixedSize()
            .task(id: isSimulatorEnabled) {
                guard isSimulatorEnabled else { return }

                for connection in store.machines.connections { connection.watchSimulators() }
                await store.localSimulator.detect()
            }
    }
}

// A SwiftUI segmented Picker can't report a click on the selected segment, which hides the mode.
private struct ModeSegments: NSViewRepresentable {
    let modes: [SessionPane]
    let selected: SessionPane?
    let choose: (SessionPane) -> Void

    final class Coordinator: NSObject {
        var modes: [SessionPane] = []
        var choose: (SessionPane) -> Void = { _ in }
        var fitting: CGSize?

        @objc func pick(_ control: NSSegmentedControl) {
            guard modes.indices.contains(control.selectedSegment) else { return }

            choose(modes[control.selectedSegment])
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: [], trackingMode: .selectOne, target: context.coordinator, action: #selector(Coordinator.pick))
        control.segmentStyle = .automatic
        updateNSView(control, context: context)
        return control
    }

    func sizeThatFits(_: ProposedViewSize, nsView control: NSSegmentedControl, context: Context) -> CGSize? {
        let fitting = context.coordinator.fitting ?? control.intrinsicContentSize
        context.coordinator.fitting = fitting
        return fitting
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.choose = choose
        if context.coordinator.modes != modes {
            context.coordinator.modes = modes
            context.coordinator.fitting = nil
            if control.segmentCount != modes.count { control.segmentCount = modes.count }
            for (index, mode) in modes.enumerated() {
                let keys = ["changes": "⇧⌘D", "files": "⇧⌘E", "browser": "⇧⌘B", "terminal": "⌘J", "tasks": "⇧⌘A", "simulator": "⇧⌘I"][mode.rawValue] ?? ""
                control.setImage(NSImage(systemSymbolName: mode.action.symbol, accessibilityDescription: mode.title), forSegment: index)
                control.setToolTip("\(mode.title) (\(keys))", forSegment: index)
                control.setWidth(32, forSegment: index)
            }
        }
        let selectedIndex = selected.flatMap { modes.firstIndex(of: $0) } ?? -1
        if control.selectedSegment != selectedIndex { control.selectedSegment = selectedIndex }
    }
}

private struct TerminalList: View {
    @Environment(Store.self) private var store

    var body: some View {
        let session = store.sessionTab
        let shown = session.flatMap { store.paneTerminal(of: $0.id) }
        List {
            Section {
                // swiftlint:disable:next foreach_inline_transform - a List needs a fixed row count per element, and a session owns a few of the window's tabs
                ForEach(session.map { session in store.tabs.filter { $0.parentTabID == session.id } } ?? []) { tab in
                    TerminalListRow(tab: tab, isSelected: tab.id == shown?.id)
                }
            } header: {
                HStack {
                    Text("Terminals")
                    Spacer()
                    Button("New Terminal", systemImage: "plus") {
                        if let session { store.newTerminal(for: session.id) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("New Terminal")
                }
            }
        }
        .listStyle(.sidebar)
    }
}

private struct TerminalListRow: View {
    let tab: Tab
    let isSelected: Bool
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "apple.terminal")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(tab.title(terminalTitle: tab.label.title, sessionTitle: nil))
                    .lineLimit(1)
                Text(MachinePath.display(tab.folder))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 0)
            Button("Close Terminal", systemImage: "xmark") { store.close(tab.id) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .font(.caption)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(theme.foreground.opacity(isSelected ? 0.1 : 0), in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .onTapGesture { store.activate(.tab(tab.id)) }
        .contextMenu {
            Button("Close Terminal") { store.close(tab.id) }
        }
    }
}

// Owned shells must start while the column is collapsed (its view then leaves the window), so they float over the split instead of living in the column.
struct PaneTerminals: View {
    let store: Store
    let column: PaneColumn

    var body: some View {
        let shown = store.sessionPane == .terminal && !store.isHarborShown ? store.sessionTab.flatMap { store.paneTerminal(of: $0.id) } : nil
        let column = column.frame
        let area = column.isEmpty ? nil : CGRect(x: column.minX, y: column.minY + TerminalPathBar.height + 1, width: column.width, height: max(column.height - TerminalPathBar.height - 1, 1))
        ZStack(alignment: .topLeading) {
            ZStack {
                ForEach(store.tabs) { tab in
                    if tab.parentTabID != nil {
                        let isShown = tab.id == shown?.id
                        TerminalSurfaceView(context: tab.terminal)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .opacity(isShown ? 1 : 0)
                            .allowsHitTesting(isShown)
                            .onChange(of: isShown, initial: true) { tab.terminal.isSurfaceVisible = isShown }
                            .background { SelectsOnFocus(store: store, id: tab.id, terminal: tab.terminal) }
                    }
                }
            }
            .frame(width: area?.width, height: area?.height)
            .frame(maxWidth: area == nil ? .infinity : nil, maxHeight: area == nil ? .infinity : nil)
            .overlay(alignment: .topTrailing) {
                if store.isSearchingPaneTerminal {
                    TerminalFindBar()
                        .padding(12)
                }
            }
            .padding(.leading, area?.minX ?? 0)
            .padding(.top, area?.minY ?? 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(store)
        .environment(\.ghosttyTheme, store.theme)
    }
}

struct SelectsOnFocus: View {
    let store: Store
    let id: Tab.ID
    let terminal: TerminalViewState

    var body: some View {
        Color.clear
            .onReceive(terminal.$isFocused.removeDuplicates().dropFirst()) { isFocused in
                if isFocused, store.selectedTabID != id { store.selectedTabID = id }
            }
    }
}
