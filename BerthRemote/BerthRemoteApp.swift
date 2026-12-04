import SwiftUI

#if DEBUG
private struct RegularWidthSnapshot: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        content.environment(\.horizontalSizeClass, UserDefaults.standard.bool(forKey: "snapshotRegularWidth") ? .regular : sizeClass)
    }
}
#endif

@main
struct BerthRemoteApp: App {
    @UIApplicationDelegateAdaptor(PushDelegate.self) var pushDelegate
    @State private var client = RemoteClient.shared
    @State private var updates = UpdateCheck()
    @AppStorage("colorScheme") private var colorScheme = "system"
    @Environment(\.scenePhase) private var scenePhase

    private var accessTitle: LocalizedStringKey {
        client.accessRequests.first?.subject == .simulator ? "Allow Simulator Access?" : "Allow Browser Access?"
    }

    private func accessMessage(for request: RemoteAccessRequest) -> String {
        let repo = URL(filePath: request.folder).lastPathComponent
        let wants = request.subject == .simulator ? "boot and control an iOS Simulator" : "open and control pages in Berth’s browser"
        return ["\(request.title) in \(repo) wants to \(wants).", request.url].compactMap(\.self).joined(separator: "\n")
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                if client.state == .connected || client.state == .reconnecting {
                    SessionListView()
                } else {
                    ConnectView()
                }
            }
            .safeAreaInset(edge: .top) {
                if client.state == .reconnecting {
                    ConnectionStatus()
                }
            }
            .sheet(item: $client.signIn) { BrowserSignInSheet(signIn: $0) }
            .alert(accessTitle, isPresented: Binding { client.accessRequests.first != nil } set: { _ in }, presenting: client.accessRequests.first) { request in
                Button("Allow for This Session") { client.answer(request, isAllowed: true) }
                if request.subject == .browser, request.url != nil, request.sessionID != nil, client.features.contains(RemoteBrowserHandoffFeature.name) {
                    Button("Allow and Sign In on iPhone") {
                        client.answer(request, isAllowed: true)
                        client.signInOnPhone(request)
                    }
                }
                Button("Deny", role: .cancel) { client.answer(request, isAllowed: false) }
            } message: { request in
                Text(accessMessage(for: request))
            }
            .onContinueUserActivity(SessionHandoff.activityType) { client.continueHandoff($0) }
            .onOpenURL { client.openSession(from: $0) }
            .environment(client)
            .environment(updates)
            #if DEBUG
            .modifier(RegularWidthSnapshot())
            .modifier(WidgetsSnapshot())
            #endif
            .preferredColorScheme(colorScheme == "light" ? .light : colorScheme == "dark" ? .dark : nil)
            .task(id: scenePhase) {
                #if DEBUG
                if RemoteClient.isDemo {
                    if scenePhase == .active, client.state != .connected { client.seedDemo() }
                    if scenePhase == .active {
                        await runSnapshotPushTap()
                        await runSnapshotLiveActivity()
                    }
                    return
                }
                #endif
                if scenePhase == .background { return client.suspend() }
                guard scenePhase == .active else { return }

                client.resume()
                #if DEBUG
                await runSnapshotIntent()
                #endif
                await updates.checkIfDue()
            }
        }
        .commands { RemoteCommands() }
    }
}
