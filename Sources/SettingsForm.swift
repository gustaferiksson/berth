import BerthCore
import SwiftUI

typealias SettingsTab = SettingsPageID

@Observable
final class SettingsNavigation {
    struct Reveal: Equatable {
        let id: SettingID
        let serial: Int
    }

    #if DEBUG
    static let isSnapshot = SettingsSnapshot.output != nil
    weak static var shown: SettingsNavigation?
    #else
    static let isSnapshot = false
    #endif

    var page: SettingsTab
    var query = ""
    var highlightedResult: SettingID?
    var highlighted: SettingID?
    private(set) var reveal: Reveal?
    @ObservationIgnored var visibleFrame = CGRect.zero
    @ObservationIgnored var rowFrames: [SettingID: CGRect] = [:]
    @ObservationIgnored var boundKeys: [SettingID: String] = [:]
    @ObservationIgnored var litRows: Set<SettingID> = []
    @ObservationIgnored var handledReveal = 0

    init(page: SettingsTab) {
        self.page = page
    }

    func open(_ id: SettingID) {
        highlighted = nil
        page = SettingsIndex.location(of: id).page.id
        reveal = Reveal(id: id, serial: (reveal?.serial ?? 0) + 1)
    }
}

struct SettingsForm<Row: View>: View {
    let page: SettingsTab
    var hidden: Set<SettingID> = []
    var footers: [SettingID: Text] = [:]
    @ViewBuilder let row: (SettingID) -> Row

    var body: some View {
        Form {
            ForEach(SettingsIndex.page(page).sections) { section in
                let entries = section.entries.filter { !hidden.contains($0.id) }
                if !entries.isEmpty {
                    Section {
                        ForEach(entries) { row($0.id) }
                    } header: {
                        if let title = section.title, let icon = section.icon {
                            Label { Text(title) } icon: { Image(icon) }
                        } else if let title = section.title {
                            Text(title)
                        }
                    } footer: {
                        let extra = footers[section.id]
                        if section.footer != nil || extra != nil {
                            VStack(alignment: .leading, spacing: 4) {
                                if let text = section.footer { Text(text) }
                                if let extra { extra }
                            }
                            .textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .settingsReveal(page: page, hidden: hidden)
    }
}

struct SettingLabel: View {
    let id: SettingID

    init(_ id: SettingID) {
        self.id = id
    }

    var body: some View {
        let entry = SettingsIndex.entry(id)
        Text(entry.title)
        if entry.showsDetail { Text(entry.detail) }
    }
}

extension View {
    func settingRow(_ id: SettingID?, key: String? = nil) -> some View {
        modifier(SettingRow(id: id, key: key))
    }

    func settingsReveal(page: SettingsTab, hidden: Set<SettingID> = []) -> some View {
        modifier(SettingsReveal(page: page, hidden: hidden))
    }
}

private struct SettingRow: ViewModifier {
    let id: SettingID?
    let key: String?
    @Environment(SettingsNavigation.self) private var navigation

    func body(content: Content) -> some View {
        if let id {
            let isHighlighted = navigation.highlighted == id
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: 8)
                        .inset(by: -6)
                        .fill(.tint.opacity(isHighlighted ? 0.25 : 0))
                }
                .animation(.easeOut(duration: 0.6), value: isHighlighted)
                .id(id)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { navigation.rowFrames[id] = $0 }
                .onChange(of: isHighlighted, initial: true) {
                    if isHighlighted { navigation.litRows.insert(id) }
                }
                .onAppear { navigation.boundKeys[id] = key ?? "" }
                .onDisappear {
                    navigation.rowFrames[id] = nil
                    navigation.boundKeys[id] = nil
                }
        } else {
            content
        }
    }
}

private struct SettingsReveal: ViewModifier {
    let page: SettingsTab
    let hidden: Set<SettingID>
    @Environment(SettingsNavigation.self) private var navigation

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { navigation.visibleFrame = $0 }
                .task(id: navigation.reveal) { await reveal(with: proxy) }
        }
    }

    private func reveal(with proxy: ScrollViewProxy) async {
        guard let request = navigation.reveal, request.serial > navigation.handledReveal, SettingsIndex.location(of: request.id).page.id == page else { return }

        navigation.handledReveal = request.serial

        var target = request.id
        while hidden.contains(target), let gate = SettingsIndex.entry(target).gate {
            target = gate
        }
        do {
            try await Task.sleep(for: .milliseconds(50))
            navigation.highlighted = target
            withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(target, anchor: .center) }
            try await Task.sleep(for: .milliseconds(350))
            proxy.scrollTo(target, anchor: .center)
            guard !SettingsNavigation.isSnapshot else { return }

            try await Task.sleep(for: .seconds(2))
            navigation.highlighted = nil
        } catch {
            return
        }
    }
}
