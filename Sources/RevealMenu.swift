import BerthUI
import SwiftUI

struct RevealMenu<Extra: View>: View {
    let target: RevealTarget
    @ViewBuilder let extra: () -> Extra
    @Environment(Store.self) private var store

    var body: some View {
        Button("Open") { store.reveal(target) }
        extra()
        if let url = target.url {
            Divider()
            Button("Open on GitHub") { store.openExternalLink(url) }
            Button("Copy Link") { copyToPasteboard(url.absoluteString) }
        }
    }
}

extension RevealMenu where Extra == EmptyView {
    init(_ target: RevealTarget) {
        self.init(target: target) { EmptyView() }
    }
}

struct EllipsisMenu<Actions: View>: View {
    var label: LocalizedStringKey = "Actions"
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        Menu(content: actions) {
            Image(systemName: "ellipsis")
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color.secondary)
                .frame(width: 22, height: 20)
                .contentShape(.rect)
                .accessibilityHidden(true)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(label)
    }
}
