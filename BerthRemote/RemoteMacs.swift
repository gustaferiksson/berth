import Foundation
import Observation
import UIKit
import WidgetKit

struct RemoteMac: Codable, Identifiable, Hashable {
    private static let legacyID = "token"

    /// Also the Keychain account of its token. The Mac paired before there could be several keeps the account it had.
    let id: String
    var name: String
    let url: URL

    init(id: String = UUID().uuidString, url: URL) {
        self.id = id
        self.url = url
        name = url.host()?.split(separator: ".").first.map(String.init) ?? "Mac"
    }

    static func legacy(url: URL) -> Self { Self(id: legacyID, url: url) }

    var draftsKey: String { id == Self.legacyID ? "drafts" : "drafts.\(id)" }
}

@Observable
final class RemoteMacs {
    static let shared = RemoteMacs()
    private static let storageKey = "remoteMacs"
    private static let primaryKey = "primaryMac"

    private(set) var clients: [RemoteClient] = []
    private(set) var groups: [RemoteGroup] = []
    var primaryID = UserDefaults.standard.string(forKey: primaryKey) {
        didSet {
            UserDefaults.standard.set(primaryID, forKey: Self.primaryKey)
            liveActivities.resendTokens()
        }
    }

    private var owners: [String: RemoteMac.ID] = [:]
    private var openedOn: [String: RemoteMac.ID] = [:]
    var openedSessionID: String?
    var moving: [String: RemoteMove] = [:]
    var startingProject: RemoteProject.ID?
    @ObservationIgnored var pushToken: String? {
        didSet { for client in clients { client.sendPushToken() } }
    }

    @ObservationIgnored private(set) lazy var liveActivities = OverviewLiveActivity { [weak self] message in
        guard let self else { return }

        for client in clients where client === liveActivityMac || client.features.contains(RemoteLiveActivityFeature.standbyName) { client.send(message(client !== liveActivityMac)) }
    }

    private init() {
        let defaults = UserDefaults.standard
        #if DEBUG
        if RemoteClient.isDemo {
            clients = RemoteClient.demoMacs.map(RemoteClient.init)
            return
        }
        #endif
        if let session = defaults.string(forKey: "remoteSession"), let mac = defaults.string(forKey: "remoteSessionMac") { openedOn[session] = mac }
        if let data = defaults.data(forKey: Self.storageKey) {
            clients = ((try? JSONDecoder().decode([RemoteMac].self, from: data)) ?? []).map(RemoteClient.init)
        } else if let url = defaults.string(forKey: "remoteURL").flatMap(RemoteClient.url(from:)) {
            clients = [RemoteClient(mac: .legacy(url: url))]
            save()
        }
    }

    /// The Mac for what isn't tied to a session, such as issues.
    var primary: RemoteClient? { clients.first { $0.mac.id == primaryID } ?? clients.first }

    // A Lock Screen activity has one update token, so only one Mac may push to it.
    private var liveActivityMac: RemoteClient? {
        guard let primary, !primary.features.isEmpty, !primary.features.contains(RemotePushFeature.name) else { return primary }

        return clients.first { $0.features.contains(RemotePushFeature.name) } ?? primary
    }

    func client(for sessionID: String) -> RemoteClient? {
        guard clients.count > 1 else { return clients.first }

        // A project's new session isn't in the groups before it has a transcript.
        let mac = owners[sessionID] ?? openedOn[sessionID] ?? clients.first { $0.projects.contains { $0.sessionID == sessionID } }?.mac.id
        return clients.first { $0.mac.id == mac }
    }

    /// Returns why the Mac could not be added.
    func add(_ url: URL, token: String) async -> String? {
        let known = clients.first { $0.mac.url == url }
        let client = known ?? RemoteClient(mac: RemoteMac(url: url))
        if let failure = await client.connect(token: token) { return failure }
        guard known == nil else { return nil }

        clients.append(client)
        save()
        sessionsChanged(of: client)
        liveActivities.resendTokens()
        return nil
    }

    func rename(_ client: RemoteClient, to name: String) {
        client.mac.name = name
        save()
    }

    func remove(_ client: RemoteClient) {
        client.disconnect()
        client.deleteToken()
        clients.removeAll { $0 === client }
        UserDefaults.standard.removeObject(forKey: client.mac.draftsKey)
        save()
        merge()
        shareOverview(of: clients.filter { $0.state == .connected })
        liveActivities.resendTokens()
    }

    func resume() {
        for client in clients { client.resume() }
    }

    func suspend() {
        for client in clients { client.suspend() }
        liveActivities.pause()
    }

    /// A Mac that starts the Lock Screen activity wakes the app in the background, where it has to hand over the update token.
    func connectInBackground() {
        guard UIApplication.shared.applicationState == .background, clients.allSatisfy({ $0.state != .connected }) else { return }

        let work = UIApplication.shared.beginBackgroundTask()
        resume()
        Task {
            try? await Task.sleep(for: .seconds(10))
            if UIApplication.shared.applicationState == .background { suspend() }
            UIApplication.shared.endBackgroundTask(work)
        }
    }

    func refresh() async {
        await withTaskGroup { group in
            for client in clients where client.state == .connected { group.addTask { await client.refresh() } }
        }
    }

    func connectionLost() {
        if !clients.contains(where: { $0.state == .connected }) { liveActivities.pause() }
    }

    func opened(_ sessionID: String, on client: RemoteClient) {
        openedOn[sessionID] = client.mac.id
        openedSessionID = sessionID
    }

    func openSession(from url: URL) {
        guard let id = RemoteSessionLink.sessionID(in: url), groups.isEmpty || groups.contains(where: { $0.sessions.contains { $0.id == id } }) else { return }

        openedSessionID = id
    }

    func continueHandoff(_ activity: NSUserActivity) {
        guard let id = SessionHandoff.sessionID(in: activity) else { return }

        openedSessionID = id
    }

    func sessionsChanged(of client: RemoteClient) {
        merge()
        shareOverview(of: clients.filter { $0 === client || $0.state == .connected })
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(clients.map(\.mac)), forKey: Self.storageKey)
    }

    private func shareOverview(of reachable: [RemoteClient]) {
        let reachableIDs = Set(reachable.map(\.mac.id))
        let shown = clients.count > 1 ? groups.map { group in
            RemoteGroup(id: group.id, title: group.title, sessions: group.sessions.filter { owners[$0.id].map(reachableIDs.contains) == true })
        } : groups
        let snapshot = WidgetSnapshot(groups: shown)
        if snapshot != WidgetSnapshot.load() {
            snapshot.save()
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.widgetKind)
        }
        if clients.isEmpty || reachable.contains(where: { $0.features.contains(RemoteLiveActivityFeature.name) }) {
            liveActivities.sync(groups: shown, hasPush: clients.contains { $0.features.contains(RemotePushFeature.name) })
        }
    }

    private func merge() {
        guard clients.count > 1 else {
            groups = clients.first?.groups ?? []
            owners = [:]
            return
        }

        // After copying one Mac to another both have the session, and the one that used it last goes on with it.
        var newest: [String: (mac: RemoteMac.ID, date: Date)] = [:]
        for client in clients {
            for session in client.groups.flatMap(\.sessions) where newest[session.id].map({ $0.date < session.lastActivity }) ?? true {
                newest[session.id] = (client.mac.id, session.lastActivity)
            }
        }
        let parts = clients.flatMap { client in
            client.groups.map { group in
                let sessions = group.sessions.filter { newest[$0.id]?.mac == client.mac.id }
                return RemoteGroup(id: group.id, title: group.title, sessions: sessions, isCollapsed: group.isCollapsed, visibleCount: min(group.visibleCount ?? sessions.count, sessions.count))
            }
        }
        let merged = Dictionary(grouping: parts.filter { !$0.sessions.isEmpty }, by: \.id).values.map { parts in
            let visibleCount = parts.reduce(0) { $0 + ($1.visibleCount ?? 0) }
            let sessions = Self.interleaved(parts.map(\.sessions))
            return RemoteGroup(id: parts[0].id, title: parts[0].title, sessions: sessions, isCollapsed: parts[0].isCollapsed, visibleCount: visibleCount < sessions.count ? visibleCount : nil)
        }
        owners = newest.mapValues(\.mac)
        groups = merged.sorted { lhs, rhs in
            let ranks = [Self.rank(of: lhs), Self.rank(of: rhs)]
            return ranks[0] == ranks[1] ? Self.newestDate(in: lhs.sessions) > Self.newestDate(in: rhs.sessions) : ranks[0] < ranks[1]
        }
    }

    private static func rank(of group: RemoteGroup) -> Int {
        let first = ["attention", "active", "working", "unread", "pinned"]
        if let rank = first.firstIndex(of: group.id) { return rank }

        switch group.id {
        case RemoteTriageFeature.snoozedGroupID: return first.count + 2
        case RemoteTriageFeature.doneGroupID: return first.count + 3
        default: return group.id == "sessions" || group.id.hasPrefix("recent:") ? first.count + 1 : first.count
        }
    }

    private static func newestDate(in sessions: [RemoteSession]) -> Date {
        sessions.map { $0.lastPrompt ?? $0.lastActivity }.max() ?? .distantPast
    }

    /// Newest first, while each Mac's own order stays as it is.
    private static func interleaved(_ lists: [[RemoteSession]]) -> [RemoteSession] {
        var rest = lists.map { $0[...] }
        var result: [RemoteSession] = []
        while let next = rest.indices.filter({ !rest[$0].isEmpty }).max(by: { newestDate(in: Array(rest[$0].prefix(1))) < newestDate(in: Array(rest[$1].prefix(1))) }) {
            result.append(rest[next].removeFirst())
        }
        return result
    }
}
