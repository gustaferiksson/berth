import BerthCore
import Foundation
import Observation
import os

@Observable
final class RemotePush {
    static let keyPathKey = "remotePushKeyPath"
    static let keyIDKey = "remotePushKeyID"
    static let teamIDKey = "remotePushTeamID"
    static let devicesKey = "remotePushDevices"
    static let mutesKey = "remotePushMutes"
    private static let logsInsteadOfSending = Snapshot.output != nil

    struct Device: Codable, Equatable {
        let token: String
        let isSandbox: Bool
    }

    private(set) var devices: [Device]
    @ObservationIgnored private var mutes: PushMutes
    @ObservationIgnored private var startDevice: Device?
    @ObservationIgnored private var updateDevice: Device?
    @ObservationIgnored private var tracker = LiveActivityTracker()
    @ObservationIgnored private var planner = LiveActivityPushPlanner()
    @ObservationIgnored private var steps: [String: LiveStep] = [:]
    @ObservationIgnored private var readingSteps: Set<String> = []
    @ObservationIgnored private var wake: Task<Void, Never>?
    @ObservationIgnored private var isDismissed = false
    @ObservationIgnored private unowned let store: Store
    @ObservationIgnored private var cachedJWT: (value: String, identity: String, issuedAt: Date)?

    init(store: Store) {
        self.store = store
        devices = UserDefaults.standard.data(forKey: Self.devicesKey).flatMap { try? JSONDecoder().decode([Device].self, from: $0) } ?? []
        mutes = UserDefaults.standard.data(forKey: Self.mutesKey).flatMap { try? JSONDecoder().decode(PushMutes.self, from: $0) } ?? PushMutes()
    }

    static func keyID(of file: URL) -> String? {
        let name = file.deletingPathExtension().lastPathComponent
        return file.pathExtension == "p8" && name.hasPrefix("AuthKey_") && name.count == 18 ? String(name.dropFirst(8)) : nil
    }

    func setMuted(_ muted: [String], for token: String) {
        guard APNs.isValidDeviceToken(token) else { return }

        mutes.set(muted, for: token)
        save()
    }

    var isConfigured: Bool {
        let defaults = UserDefaults.standard
        let path = defaults.string(forKey: Self.keyPathKey) ?? ""
        return FileManager.default.isReadableFile(atPath: path)
            && !(defaults.string(forKey: Self.keyIDKey) ?? "").isEmpty
            && !(defaults.string(forKey: Self.teamIDKey) ?? "").isEmpty
    }

    func register(token: String, isSandbox: Bool) {
        guard APNs.isValidDeviceToken(token) else { return }

        let device = Device(token: token.lowercased(), isSandbox: isSandbox)
        guard devices.last != device else { return }

        devices = Array((devices.filter { $0.token != device.token } + [device]).suffix(APNs.maxDevices))
        save()
    }

    func registerStartToken(_ token: String, isSandbox: Bool) {
        guard APNs.isValidDeviceToken(token) else { return }

        startDevice = Device(token: token.lowercased(), isSandbox: isSandbox)
        syncActivities()
    }

    func registerUpdateToken(_ token: String, isSandbox: Bool) {
        guard APNs.isValidDeviceToken(token) else { return }

        updateDevice = Device(token: token.lowercased(), isSandbox: isSandbox)
        planner.updateTokenArrived()
        syncActivities()
    }

    func endActivity() {
        wake?.cancel()
        wake = nil
        if (planner.lastSent?.active ?? 0) > 0 { isDismissed = true }
        updateDevice = nil
        planner.activityEnded()
    }

    func syncActivities() {
        wake?.cancel()
        wake = nil
        let sources = store.liveBySession.compactMap { id, live -> LiveActivityState.Source? in
            guard let session = store.sessionsByID[id], session.agent.harness.supports(.remote),
                  !MachinePath.isElsewhere(session.cwd) || store.machines.connection(for: session.cwd)?.state == .connected
            else { return nil }

            let since = live.statusUpdatedAt.map { Date(timeIntervalSince1970: $0 / 1000) }
            return .init(id: id, title: session.title, folder: session.checkout, status: live.status, waitingFor: live.waitingFor, isCompacting: live.isCompacting, statusSince: since, step: steps[id]?.phrase)
        }
        let busy = Set(sources.filter { $0.status == "busy" }.map(\.id))
        let known = Set(sources.map(\.id))
        steps = steps.filter { known.contains($0.key) }
        if !Self.logsInsteadOfSending, startDevice != nil || updateDevice != nil {
            for id in busy where !readingSteps.contains(id) {
                guard let session = store.sessionsByID[id],
                      let read = session.agent.harness.readTranscript,
                      let url = store.sessionIndex(for: session.agent).url(ofSession: id)
                else { continue }

                readingSteps.insert(id)
                let previous = steps[id] ?? LiveStep()
                Task { @MainActor [weak self] in
                    let step = await Task.detached {
                        var step = previous
                        step.read(url, using: read)
                        return step
                    }.value
                    guard let self else { return }

                    readingSteps.remove(id)
                    guard store.liveBySession[id]?.status == "busy" else { return }

                    steps[id] = step
                    if previous.phrase != step.phrase { syncActivities() }
                }
            }
        }

        let now = Date.now
        let state = tracker.state(from: sources, now: now)
        guard let state, state.active > 0 else {
            isDismissed = false
            if let state, updateDevice != nil {
                if planner.action(for: state, hasUpdateToken: true, hasStartToken: false, now: now) == .update { updateDevice.map { sendActivity(.update, state, to: $0) } }

                wake = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(LiveActivityState.doneVisible + 1))
                    guard !Task.isCancelled else { return }

                    self?.syncActivities()
                }
                return
            }
            let final = state ?? planner.lastSent ?? .init(rows: [], active: 0, attention: 0)
            planner.activityEnded()
            guard let updateDevice else { return }

            sendActivity(.end, final, to: updateDevice)
            self.updateDevice = nil
            return
        }
        guard !isDismissed else { return }

        if let action = planner.action(for: state, hasUpdateToken: updateDevice != nil, hasStartToken: startDevice != nil, now: now) {
            switch action {
            case .update: updateDevice.map { sendActivity(.update, state, to: $0) }
            case .start: startDevice.map { sendActivity(.start, state, to: $0) }
            }
        }

        guard updateDevice != nil, let due = planner.nextDue(now: now) else { return }

        let delay = max(1, due.timeIntervalSince(now))
        wake = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }

            self?.syncActivities()
        }
    }

    func notify(_ alert: PushAlert, sessionID: String, title: String) {
        if Self.logsInsteadOfSending { print("would push \(sessionID): \(title) | \(alert.body)") }
        guard !Self.logsInsteadOfSending, isConfigured, !devices.isEmpty else { return }

        Task { _ = await deliver(alert, sessionID: sessionID, title: title) }
    }

    func sendTest() async -> String {
        guard isConfigured else { return "Choose the key file and enter the Key ID and Team ID first." }
        guard !devices.isEmpty else { return "No phone has registered yet. Open Berth Remote and allow notifications." }

        let outcomes = await deliver(.test, sessionID: "test", title: "Berth")
        let delivered = outcomes.count(where: { $0 == .delivered })
        let failure = outcomes.compactMap { outcome -> String? in
            guard case let .rejected(reason) = outcome else { return nil }

            return reason
        }.first
        if let failure { return "Apple rejected the notification (\(failure))." }

        return delivered == 0 ? "The phone is no longer registered. Open Berth Remote to register it again." : "Sent to \(delivered) \(delivered == 1 ? "phone" : "phones")."
    }

    private func deliver(_ alert: PushAlert, sessionID: String, title: String) async -> [APNsOutcome] {
        guard let jwt = try? await providerToken() else { return [.rejected("The key file can’t be read")] }

        var outcomes: [APNsOutcome] = []
        for device in devices where mutes.allows(alert, for: device.token) {
            let outcome = await send(alert, sessionID: sessionID, title: title, jwt: jwt, to: device)
            if outcome == .unregistered { forget(device) }
            if case let .rejected(reason) = outcome, reason.hasSuffix("ProviderToken") { cachedJWT = nil }
            outcomes.append(outcome)
        }
        return outcomes
    }

    private func sendActivity(_ event: LiveActivityEvent, _ state: LiveActivityState, to device: Device) {
        if Self.logsInsteadOfSending { print("would push live activity \(event.rawValue) active \(state.active) attention \(state.attention) rows \(state.rows.map { "\($0.title) \($0.phase.rawValue)" })") }
        guard !Self.logsInsteadOfSending, isConfigured else { return }

        Task {
            let status: Int
            let apnsID: String
            let reason: String
            do {
                let jwt = try await providerToken()
                let request = try APNs.liveActivityRequest(deviceToken: device.token, isSandbox: device.isSandbox, jwt: jwt, event: event, state: state, now: .now)
                let (data, response) = try await URLSession.shared.data(for: request)
                let http = response as? HTTPURLResponse
                status = http?.statusCode ?? 0
                apnsID = http?.value(forHTTPHeaderField: "apns-id") ?? "none"

                switch APNs.outcome(statusCode: status, body: data) {
                case .delivered:
                    reason = "none"

                case let .rejected(rejection):
                    reason = rejection
                    if rejection.hasSuffix("ProviderToken") { cachedJWT = nil }

                case .unregistered:
                    let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                    reason = body?["reason"] as? String ?? "Unregistered"
                    if updateDevice == device {
                        updateDevice = nil
                        wake?.cancel()
                        wake = nil
                    }
                    if startDevice == device { startDevice = nil }
                }
            } catch {
                status = 0
                apnsID = "none"
                reason = error.localizedDescription
            }
            remoteLog.notice("Live Activity \(event.rawValue, privacy: .public) rows \(state.rows.count, privacy: .public) active \(state.active, privacy: .public) attention \(state.attention, privacy: .public) status \(status, privacy: .public) apns-id \(apnsID, privacy: .public) reason \(reason, privacy: .public)")
        }
    }

    private func send(_ alert: PushAlert, sessionID: String, title: String, jwt: String, to device: Device) async -> APNsOutcome {
        do {
            let request = try APNs.request(deviceToken: device.token, isSandbox: device.isSandbox, jwt: jwt, sessionID: sessionID, title: title, alert: alert)
            let (data, response) = try await URLSession.shared.data(for: request)
            return APNs.outcome(statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
        } catch {
            return .rejected(error.localizedDescription)
        }
    }

    private func providerToken() async throws -> String {
        let defaults = UserDefaults.standard
        let path = defaults.string(forKey: Self.keyPathKey) ?? ""
        let keyID = defaults.string(forKey: Self.keyIDKey) ?? ""
        let teamID = defaults.string(forKey: Self.teamIDKey) ?? ""
        let identity = [path, keyID, teamID].joined(separator: "|")
        if let cachedJWT, cachedJWT.identity == identity, Date.now.timeIntervalSince(cachedJWT.issuedAt) < APNs.jwtLifetime { return cachedJWT.value }

        let pem = try await Task.detached(operation: { try String(contentsOfFile: path, encoding: .utf8) }).value
        let value = try APNs.jwt(keyID: keyID, teamID: teamID, privateKeyPEM: pem, issuedAt: .now)

        cachedJWT = (value, identity, .now)
        return value
    }

    private func forget(_ device: Device) {
        devices.removeAll { $0 == device }
        mutes.forget(device.token)
        save()
    }

    private func save() {
        guard store.persistsTabs, let data = try? JSONEncoder().encode(devices), let mutesData = try? JSONEncoder().encode(mutes) else { return }

        UserDefaults.standard.set(data, forKey: Self.devicesKey)
        UserDefaults.standard.set(mutesData, forKey: Self.mutesKey)
    }
}
