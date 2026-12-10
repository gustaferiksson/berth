import SwiftUI

struct UnloadConfirmSheet: View {
    let pending: PendingUnload
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Stop ^[\(pending.children.count) running agent](inflect: true)?")
                .font(.headline)
            Text("The agents this session started are still working. Unloading it stops them too.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(pending.childTitles.enumerated()), id: \.offset) { _, title in
                    Label(title, systemImage: "arrow.turn.down.right")
                        .lineLimit(1)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Unload and Stop", role: .destructive, action: confirm)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}
