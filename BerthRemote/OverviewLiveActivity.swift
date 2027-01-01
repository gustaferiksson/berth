import ActivityKit
import Foundation
import os

private let log = Logger(subsystem: "dev.gustaf.berth.remote", category: "liveActivity")

final class OverviewLiveActivity {
    private var tracker = LiveActivityTracker()
    private var startToken: String?
    private var updateTokens: [String: String] = [:]
    private var keptID: String?
    private var lastState: LiveActivityState?
    private var isDismissed = false
    private var heartbeat: Task<Void, Never>?
    private var followed: Set<String> = []
    private var observers: [Task<Void, Never>] = []
    private static let refreshAfter: TimeInterval = 60
    private let send: (_ message: (_ isStandby: Bool) -> RemoteClientMessage) -> Void

    init(send: @escaping (_ message: (_ isStandby: Bool) -> RemoteClientMessage) -> Void) {
        self.send = send
        observers = [
            Task { [weak self] in
                await Self.observeStartTokens { self?.register(startToken: $0) }
            },
            Task { [weak self] in
                for await activity in Activity<OverviewActivityAttributes>.activityUpdates {
                    self?.follow(activity)
                    self?.endExtras(keeping: activity.id)
                }
            },
        ]
        Activity<OverviewActivityAttributes>.activities.forEach(follow)
        endExtras()
    }

    func sync(groups: [RemoteGroup], hasPush: Bool) {
        guard !hasPush else { return pause() }

        let sessions = Dictionary(groups.flatMap(\.sessions).map { ($0.id, $0) }) { first, _ in first }
        let sources = sessions.values.map { session in
            LiveActivityState.Source(id: session.id, title: session.title, folder: session.folder, status: session.status, waitingFor: session.waitingFor, statusSince: session.status == "busy" ? session.turnStartedAt : nil)
        }
        let state = tracker.state(from: sources, now: .now)?.updated(at: .now)
        let all = Self.liveActivities()
        endExtras(keeping: keptID)
        let live = all.first { $0.id == keptID } ?? all.first
        guard let state, state.active > 0 else {
            isDismissed = false
            guard live != nil else { return }

            lastState = nil
            pause()
            let final = state ?? .init(rows: [], active: 0, attention: 0)
            for activity in all {
                let id = activity.id
                Task { await Self.end(id: id, with: final) }
            }
            return
        }

        lastState = state
        guard !isDismissed, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        guard let live else { return start(state) }

        startHeartbeat()
        guard !live.content.state.hasSameContent(as: state) || (live.content.staleDate?.timeIntervalSinceNow ?? 0) < LiveActivityState.staleAfterWithoutPush - Self.refreshAfter else { return }

        let id = live.id
        Task { await Self.update(id: id, to: state) }
    }

    func pause() {
        heartbeat?.cancel()
        heartbeat = nil
    }

    private func startHeartbeat() {
        guard heartbeat == nil else { return }

        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(LiveActivityState.staleAfterWithoutPush / 2))
                guard !Task.isCancelled, let self else { return }
                guard let state = lastState, let id = keptID ?? Self.liveActivities().first?.id else { return pause() }

                await Self.update(id: id, to: state.updated(at: .now))
            }
        }
    }

    func resendTokens() {
        if let startToken { register(startToken: startToken) }
        reportUpdateToken()
    }

    func start(_ state: LiveActivityState) {
        for ended in Activity<OverviewActivityAttributes>.activities {
            let id = ended.id
            Task { await Self.endNow(id: id) }
        }
        do {
            let activity = try Activity.request(attributes: OverviewActivityAttributes(), content: .init(state: state, staleDate: .now + LiveActivityState.staleAfterWithoutPush), pushType: .token)
            log.info("started \(activity.id, privacy: .public)")
            follow(activity)
            keptID = activity.id
            startHeartbeat()
        } catch {
            log.error("request failed \(error.localizedDescription, privacy: .public)")
        }
    }

    private func follow(_ activity: Activity<OverviewActivityAttributes>) {
        guard followed.insert(activity.id).inserted else { return }

        let id = activity.id
        observers.append(Task { [weak self] in
            await Self.observeTokens(of: id) { self?.register(updateToken: $0, of: id) }
        })
        observers.append(Task { [weak self] in
            await Self.observeEnd(of: id) { self?.finished(id, byUser: $0) }
        })
    }

    private func register(startToken token: String) {
        startToken = token
        send { .liveActivityStartToken(token: token, isSandbox: RemoteClient.isSandboxBuild, isStandby: $0) }
    }

    private func register(updateToken token: String, of id: String) {
        updateTokens[id] = token
        if keptID == nil { keptID = id }
        if keptID == id { reportUpdateToken() }
        RemoteMacs.shared.connectInBackground()
    }

    private func reportUpdateToken() {
        guard let keptID, let token = updateTokens[keptID] else { return }

        send { _ in .liveActivityUpdateToken(token: token, isSandbox: RemoteClient.isSandboxBuild) }
    }

    // The Mac pushes updates to one token and starts a new activity when it has none, so at most one activity may exist and its token is the one reported.
    private func endExtras(keeping preferred: String? = nil) {
        let live = Self.liveActivities()
        guard let kept = live.first(where: { $0.id == preferred }) ?? live.first else { return }

        for extra in live where extra.id != kept.id {
            let id = extra.id
            followed.remove(id)
            updateTokens[id] = nil
            Task { await Self.endNow(id: id) }
        }
        let changed = keptID != kept.id
        keptID = kept.id
        if changed || live.count > 1 { reportUpdateToken() }
    }

    private func finished(_ id: String, byUser: Bool) {
        guard followed.remove(id) != nil else { return }

        updateTokens[id] = nil
        guard keptID == id else { return }

        keptID = nil
        if let next = Self.liveActivities().first(where: { $0.id != id }) {
            keptID = next.id
            reportUpdateToken()
            return
        }
        if byUser, (lastState?.active ?? 0) > 0 { isDismissed = true }
        send { _ in .liveActivityEnded }
    }

    // ActivityKit can deadlock when a subscription starts while a token arrives, which must not freeze the main thread.
    @concurrent private nonisolated static func observeStartTokens(_ handle: @escaping @MainActor (String) -> Void) async {
        for await token in Activity<OverviewActivityAttributes>.pushToStartTokenUpdates { await handle(token.hex) }
    }

    @concurrent private nonisolated static func observeTokens(of id: String, _ handle: @escaping @MainActor (String) -> Void) async {
        guard let activity = Activity<OverviewActivityAttributes>.activities.first(where: { $0.id == id }) else { return }

        for await token in activity.pushTokenUpdates { await handle(token.hex) }
    }

    @concurrent private nonisolated static func observeEnd(of id: String, _ handle: @escaping @MainActor (Bool) -> Void) async {
        guard let activity = Activity<OverviewActivityAttributes>.activities.first(where: { $0.id == id }) else { return }

        for await state in activity.activityStateUpdates where state == .ended || state == .dismissed { await handle(state == .dismissed) }
    }

    // A stale activity (past its staleDate while the app was backgrounded) is still on screen, so it counts as live. Newest first.
    private static func liveActivities() -> [Activity<OverviewActivityAttributes>] {
        Activity<OverviewActivityAttributes>.activities
            .filter { $0.activityState == .active || $0.activityState == .stale }
            .sorted { ($0.content.state.updatedAt ?? .distantPast) > ($1.content.state.updatedAt ?? .distantPast) }
    }

    private nonisolated static func endNow(id: String) async {
        await Activity<OverviewActivityAttributes>.activities.first { $0.id == id }?.end(nil, dismissalPolicy: .immediate)
    }

    private nonisolated static func update(id: String, to state: LiveActivityState) async {
        guard let activity = Activity<OverviewActivityAttributes>.activities.first(where: { $0.id == id }) else { return }

        await activity.update(.init(state: state.carrying(from: activity.content.state), staleDate: .now + LiveActivityState.staleAfterWithoutPush))
    }

    private nonisolated static func end(id: String, with state: LiveActivityState) async {
        await Activity<OverviewActivityAttributes>.activities.first { $0.id == id }?.end(.init(state: state, staleDate: nil), dismissalPolicy: .after(.now + TimeInterval(LiveActivityState.dismissAfter)))
    }
}

private extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

#if DEBUG
func runSnapshotLiveActivity() async {
    guard let preset = UserDefaults.standard.string(forKey: "snapshotLiveActivity") else { return }

    let state = LiveActivityState.fixture(preset)
    for activity in Activity<OverviewActivityAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
    RemoteMacs.shared.liveActivities.start(state)
    print("snapshotLiveActivity \(preset) started, activities \(Activity<OverviewActivityAttributes>.activities.count)")
}

extension LiveActivityState {
    static func fixture(_ preset: String) -> Self {
        let now = Date.now
        let approval = Row(id: "demo-waiting", title: "Repair the import checks", repo: "fieldnotes", phase: .approval)
        let working = Row(id: "demo-busy-index", title: "Rebuild the index", repo: "atlas-api", phase: .working, since: now - 120, step: "Running swift test")
        let tides = Row(id: "demo-busy-charts", title: "Update the tide charts", repo: "tidewater", phase: .working, since: now - 240, step: "Reading Ledger.swift")
        let compacting = Row(id: "demo-compacting", title: "Rebuild the index", repo: "atlas-api", phase: .working, isCompacting: true, since: now - 180, step: "Reading Index.swift")
        let shell = Row(id: "demo-shell", title: "Export the tide archive", repo: "tidewater", phase: .shell)
        let done = Row(id: "demo-done", title: "Ship the harbor log export", repo: "harbor-log", phase: .done)
        switch preset {
        case "working": return .init(rows: [working], active: 1, attention: 0)
        case "compacting": return .init(rows: [compacting, working], active: 2, attention: 0)
        case "done": return .init(rows: [done, .init(id: "demo-pinned", title: "Add a printable harbor log", repo: "harbor-log", phase: .done)], active: 0, attention: 0)
        case "shell": return .init(rows: [shell], active: 1, attention: 0)
        case "attention": return .init(rows: [approval], active: 1, attention: 1)
        default: return .init(rows: [approval, working, tides], active: 3, attention: 1)
        }
    }
}
#endif
