import SwiftUI

struct ConversationStyle: ViewModifier {
    @AppStorage("conversationFont") private var font = "system"
    @AppStorage("conversationTextSize") private var textSize = 0.0
    @AppStorage("conversationLineSpacing") private var lineSpacing = 2.0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        let sizes = DynamicTypeSize.allCases
        let index = (sizes.firstIndex(of: dynamicTypeSize) ?? 3) + Int(textSize)

        content
            .fontDesign(font == "rounded" ? .rounded : font == "serif" ? .serif : font == "monospaced" ? .monospaced : nil)
            .dynamicTypeSize(sizes[min(max(index, 0), sizes.count - 1)])
            .lineSpacing(lineSpacing)
    }
}

private struct MacSettingsView: View {
    let client: RemoteClient

    @Environment(RemoteMacs.self) private var macs
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingRemoval = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Name") {
                    TextField("Name", text: Binding { client.mac.name } set: { macs.rename(client, to: $0) })
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Address") {
                    Text(client.mac.url.absoluteString)
                        .monospaced()
                }
                LabeledContent("Status", value: client.status)
            } footer: {
                Text("To revoke this device’s access, use Regenerate Token in Berth’s Remote settings on the Mac.")
            }
            Section {
                Button("Remove Mac", role: .destructive) { isConfirmingRemoval = true }
                    .confirmationDialog("Remove \(client.mac.name)?", isPresented: $isConfirmingRemoval, titleVisibility: .visible) {
                        Button("Remove", role: .destructive) {
                            dismiss()
                            macs.remove(client)
                        }
                    } message: {
                        Text("Its sessions no longer show on this device. Nothing changes on the Mac.")
                    }
            }
        }
        .navigationTitle(client.mac.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private extension RemoteClient {
    var status: String {
        switch state {
        case .connected: "Connected"
        case .connecting: "Connecting…"
        case .reconnecting: "Reconnecting…"
        case let .disconnected(reason): reason ?? "Not connected"
        }
    }
}

struct SettingsView: View {
    @Environment(RemoteMacs.self) private var macs
    @Environment(\.dismiss) private var dismiss
    @AppStorage("conversationFont") private var font = "system"
    @AppStorage("conversationTextSize") private var textSize = 0.0
    @AppStorage("conversationCodeSize") private var codeSize = "medium"
    @AppStorage("conversationLineSpacing") private var lineSpacing = 2.0
    @AppStorage("colorScheme") private var colorScheme = "system"
    @AppStorage(UsageMeterStyle.key) private var usageMeterStyle = UsageMeterStyle.rings
    @AppStorage(UsageMeterStyle.showsPercentagesKey) private var showsUsagePercentages = true
    @State private var isAddingMac = false
    @AppStorage("notify.needsYou") private var notifiesNeedsYou = true
    @AppStorage("notify.finished") private var notifiesFinished = true
    @AppStorage("notify.browserAccess") private var notifiesBrowserAccess = true
    @AppStorage("notify.simulatorAccess") private var notifiesSimulatorAccess = true

    private static let preview = Turn(
        id: "preview",
        prompt: RemoteEntry(id: "preview-prompt", kind: .prompt, text: "Why does the import fail on CI?"),
        parts: [.reply(RemoteEntry(id: "preview-reply", kind: .reply, text: "The parser reads dates in the runner’s time zone. Pin it to **Stockholm**:\n```swift\nformatter.timeZone = TimeZone(identifier: \"Europe/Stockholm\")\n```"))]
    )

    var body: some View {
        NavigationStack {
            Form {
                Section("Macs") {
                    ForEach(macs.clients, id: \.mac.id) { client in
                        NavigationLink {
                            MacSettingsView(client: client)
                        } label: {
                            LabeledContent(client.mac.name, value: client.status)
                        }
                    }
                    Button("Add Mac", systemImage: "plus") { isAddingMac = true }
                }
                if macs.clients.count > 1 {
                    Section {
                        Picker("Primary Mac", selection: Binding { macs.primary?.mac.id } set: { macs.primaryID = $0 }) {
                            ForEach(macs.clients, id: \.mac.id) { Text($0.mac.name).tag(Optional($0.mac.id)) }
                        }
                    } footer: {
                        Text("Issues and PRs come from this Mac. It also updates the Lock Screen activity, and another Mac that can send notifications takes over while it is off.")
                    }
                }
                if macs.clients.contains(where: { $0.features.contains(RemotePushPreferencesFeature.name) }) {
                    Section {
                        Toggle("Needs your input", isOn: $notifiesNeedsYou)
                        Toggle("Finished", isOn: $notifiesFinished)
                        Toggle("Browser access requests", isOn: $notifiesBrowserAccess)
                        Toggle("Simulator access requests", isOn: $notifiesSimulatorAccess)
                    } header: {
                        Text("Notifications")
                    } footer: {
                        Text("Choose what your \(macs.clients.count > 1 ? "Macs notify" : "Mac notifies") this device about. The Lock Screen activity keeps updating.")
                    }
                    .onChange(of: [notifiesNeedsYou, notifiesFinished, notifiesBrowserAccess, notifiesSimulatorAccess]) { for client in macs.clients { client.sendPushPreferences() } }
                }
                Section("Preview") {
                    TurnView(sessionID: "preview", turn: Self.preview, isFinished: true, isWorking: false, turnStartedAt: nil, liveCall: nil, openChanges: nil)
                        .modifier(ConversationStyle())
                        .environment(macs.primary)
                        .allowsHitTesting(false)
                        .padding(.vertical, 8)
                }
                Section {
                    Picker("Font", selection: $font) {
                        Text("System").tag("system")
                        Text("Rounded").tag("rounded")
                        Text("Serif").tag("serif")
                        Text("Monospaced").tag("monospaced")
                    }
                    LabeledContent {
                        Slider(value: $textSize, in: -2...3, step: 1) {
                            Text("Text Size")
                        } minimumValueLabel: {
                            Image(systemName: "textformat.size.smaller")
                                .accessibilityLabel("Smaller")
                        } maximumValueLabel: {
                            Image(systemName: "textformat.size.larger")
                                .accessibilityLabel("Larger")
                        }
                    } label: {
                        Text("Text Size")
                    }
                    Picker("Code Size", selection: $codeSize) {
                        Text("Small").tag("small")
                        Text("Medium").tag("medium")
                        Text("Large").tag("large")
                    }
                    LabeledContent {
                        Slider(value: $lineSpacing, in: 0...8, step: 1) {
                            Text("Line Spacing")
                        }
                    } label: {
                        Text("Line Spacing")
                    }
                } header: {
                    Text("Conversation")
                } footer: {
                    Text("Text Size adds to the size set in the Settings app.")
                }
                Section {
                    NavigationLink("Quick Replies") { QuickRepliesEditor() }
                }
                Section("Appearance") {
                    Picker("Appearance", selection: $colorScheme) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    .pickerStyle(.segmented)
                    Picker("Usage Meter Style", selection: $usageMeterStyle) {
                        Text("Grid").tag(UsageMeterStyle.grid)
                        Text("Rings").tag(UsageMeterStyle.rings)
                    }
                    Toggle("Show Percentages", isOn: $showsUsagePercentages)
                }
                Section("About") {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .sheet(isPresented: $isAddingMac) { ConnectView(isSheet: true) }
        }
    }
}
