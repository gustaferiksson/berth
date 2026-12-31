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
    @State private var macs = RemoteMacs.shared
    @State private var updates = UpdateCheck()
    @AppStorage("colorScheme") private var colorScheme = "system"
    @Environment(\.scenePhase) private var scenePhase

    private var asking: RemoteClient? { macs.clients.first { !$0.accessRequests.isEmpty } }

    private var accessTitle: LocalizedStringKey {
        asking?.accessRequests.first?.subject == .simulator ? "Allow Simulator Access?" : "Allow Browser Access?"
    }

    private func accessMessage(for request: RemoteAccessRequest) -> String {
        let repo = URL(filePath: request.folder).lastPathComponent
        let place = macs.clients.count > 1 ? asking.map { "\(repo) on \($0.mac.name)" } ?? repo : repo
        let wants = request.subject == .simulator ? "boot and control an iOS Simulator" : "open and control pages in Berth’s browser"
        return ["\(request.title) in \(place) wants to \(wants).", request.url].compactMap(\.self).joined(separator: "\n")
    }

    var body: some Scene {
        WindowGroup {
            let asking = asking
            let signingIn = macs.clients.first { $0.signIn != nil }

            ZStack {
                if macs.clients.contains(where: { $0.state == .connected || $0.state == .reconnecting }) {
                    SessionListView()
                } else {
                    ConnectView()
                }
            }
            .sheet(item: Binding { signingIn?.signIn } set: { signingIn?.signIn = $0 }) { signIn in
                BrowserSignInSheet(signIn: signIn)
                    .environment(signingIn)
            }
            .alert(accessTitle, isPresented: Binding { asking != nil } set: { _ in }, presenting: asking?.accessRequests.first) { request in
                Button("Allow for This Session") { asking?.answer(request, isAllowed: true) }
                if request.subject == .browser, request.url != nil, request.sessionID != nil, asking?.features.contains(RemoteBrowserHandoffFeature.name) == true {
                    Button("Allow and Sign In on \(UIDevice.current.model)") {
                        asking?.answer(request, isAllowed: true)
                        asking?.signInOnPhone(request)
                    }
                }
                Button("Deny", role: .cancel) { asking?.answer(request, isAllowed: false) }
            } message: { request in
                Text(accessMessage(for: request))
            }
            .onContinueUserActivity(SessionHandoff.activityType) { macs.continueHandoff($0) }
            .onOpenURL { macs.openSession(from: $0) }
            .environment(macs)
            .environment(updates)
            #if DEBUG
            .modifier(RegularWidthSnapshot())
            .modifier(WidgetsSnapshot())
            #endif
            .preferredColorScheme(colorScheme == "light" ? .light : colorScheme == "dark" ? .dark : nil)
            .task(id: scenePhase) {
                #if DEBUG
                if RemoteClient.isDemo {
                    if scenePhase == .active { for client in macs.clients where client.state != .connected { client.seedDemo() } }
                    if scenePhase == .active {
                        await runSnapshotPushTap()
                        await runSnapshotLiveActivity()
                        if let client = macs.clients.first { await TranscriptProbe.runIfRequested(client: client) }
                    }
                    return
                }
                #endif
                if scenePhase == .background { return macs.suspend() }
                guard scenePhase == .active else { return }

                macs.resume()
                #if DEBUG
                await runSnapshotIntent()
                #endif
                await updates.checkIfDue()
            }
        }
        .commands { RemoteCommands() }
    }
}
