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

    private(set) var page: SettingsTab
    private(set) var back: [SettingsTab] = []
    private(set) var forward: [SettingsTab] = []
    var query = ""
    var highlightedResult: SettingID?
    var highlighted: SettingID?
    private(set) var reveal: Reveal?
    @ObservationIgnored var visibleFrame = CGRect.zero
    @ObservationIgnored var rowFrames: [SettingID: CGRect] = [:]
    @ObservationIgnored var linkFrames: [SettingsTab: CGRect] = [:]
    @ObservationIgnored var boundKeys: [SettingID: String] = [:]
    @ObservationIgnored var litRows: Set<SettingID> = []
    @ObservationIgnored var handledReveal = 0

    init(page: SettingsTab) {
        self.page = page
        back = SettingsIndex.page(page).parent.map { [$0] } ?? []
    }

    func go(to page: SettingsTab) {
        guard page != self.page else { return }

        back.append(self.page)
        forward = []
        self.page = page
    }

    func goBack() {
        guard let previous = back.popLast() else { return }

        forward.append(page)
        page = previous
    }

    func goForward() {
        guard let next = forward.popLast() else { return }

        back.append(page)
        page = next
    }

    func open(_ id: SettingID) {
        highlighted = nil
        go(to: SettingsIndex.location(of: id).page.id)
        reveal = Reveal(id: id, serial: (reveal?.serial ?? 0) + 1)
    }
}

struct SettingsForm<Row: View>: View {
    let page: SettingsTab
    var hidden: Set<SettingID> = []
    var footers: [SettingID: Text] = [:]
    var values: [SettingsTab: String] = [:]
    @ViewBuilder let row: (SettingID) -> Row

    var body: some View {
        let subpages = SettingsIndex.subpages(of: page)
        Form {
            Section { SettingsHero(page: SettingsIndex.page(page)) }
            ForEach(SettingsIndex.page(page).sections) { section in
                let entries = section.entries.filter { !hidden.contains($0.id) }
                if !entries.isEmpty {
                    Section {
                        ForEach(entries) { row($0.id) }
                    } header: {
                        if let title = section.title { Text(title) }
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
            if !subpages.isEmpty {
                Section {
                    ForEach(subpages) { SettingsLink(page: $0, value: values[$0.id]) }
                }
            }
        }
        .formStyle(.grouped)
        .settingsReveal(page: page, hidden: hidden)
    }
}

struct SettingsIcon: View {
    let page: SettingsPage
    let size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(page.tint.color.gradient)
            .frame(width: size, height: size)
            .overlay {
                if let image = page.image {
                    Image(image)
                        .resizable()
                        .scaledToFit()
                        .padding(size * 0.2)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: page.symbol)
                        .resizable()
                        .scaledToFit()
                        .fontWeight(.medium)
                        .padding(size * 0.19)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(.white)
            .accessibilityHidden(true)
    }
}

private struct SettingsHero: View {
    let page: SettingsPage

    var body: some View {
        VStack(spacing: 8) {
            SettingsIcon(page: page, size: 60)
                .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
            Text(page.title)
                .font(.title2.bold())
            Text(page.summary)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .padding(.horizontal, 24)
        .accessibilityElement(children: .combine)
    }
}

private struct SettingsLink: View {
    let page: SettingsPage
    let value: String?
    @Environment(SettingsNavigation.self) private var navigation

    var body: some View {
        Button {
            navigation.go(to: page.id)
        } label: {
            HStack(spacing: 10) {
                SettingsIcon(page: page, size: 20)
                Text(page.title)
                Spacer()
                if let value {
                    Text(value)
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { navigation.linkFrames[page.id] = $0 }
    }
}

extension SettingsTint {
    var color: Color {
        switch self {
        case .gray: .gray
        case .graphite: .gray.mix(with: .black, by: 0.5)
        case .blue: .blue
        case .cyan: .cyan
        case .teal: .teal
        case .green: .green
        case .orange: .orange
        case .red: .red
        case .pink: .pink
        case .purple: .purple
        case .indigo: .indigo
        }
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
