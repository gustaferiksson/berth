import SwiftUI

struct AddMacSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var name = ""
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add Mac")
                .font(.headline)
            Text("On the other Mac, open Berth’s Settings, then Remote, and choose Copy Link for Another Mac.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Form {
                SecureField("Link", text: $link, prompt: Text("Paste the link"))
                TextField("Name", text: $name, prompt: Text("Mac mini"))
            }
            .formStyle(.columns)
            if let failure {
                Text(failure)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    failure = store.machines.add(link: link, name: name)
                    if failure == nil { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(link.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
