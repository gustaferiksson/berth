#if DEBUG
import AppKit
import BerthCore
import Foundation

extension Snapshot {
    private struct HostedDelegateProbe {
        let store: Store
        let root: URL
        let script: String

        func check(_ label: String, _ passes: Bool) {
            guard passes else { Snapshot.fail("FAIL \(label)") }

            print("PASS \(label)")
            fflush(stdout)
        }

        func wait(_ label: String, until: () -> Bool) async {
            let deadline = Date.now + 24
            while Date.now < deadline {
                if until() {
                    check(label, true)
                    return
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
            check(label, until())
        }

        func mark(_ name: String) {
            do {
                try Data().write(to: root.appending(path: name))
            } catch {
                Snapshot.fail("FAIL could not write \(name): \(error)")
            }
        }

        func marked(_ name: String) -> Bool {
            FileManager.default.fileExists(atPath: root.appending(path: name).path)
        }

        func command(_ role: String) -> String {
            let arguments = [script, root.path, role, Store.claudeDirectory.path, Store.codexDirectory.path]
            return "exec /usr/bin/ruby " + arguments.map { "'" + $0.replacing("'", with: "'\\''") + "'" }.joined(separator: " ")
        }

        func call(_ operation: ControlOp, as parent: Tab.ID, to child: Tab.ID? = nil, text: String? = nil, title: String? = nil) async -> ControlResponse {
            let environment = store.control.environment(for: parent)
            guard let token = environment[ControlEnvironment.token], let socket = environment[ControlEnvironment.socket] else {
                Snapshot.fail("FAIL fixture control socket is unavailable")
            }

            let request = ControlRequest(
                token: token, caller: parent.uuidString, operation: operation, tab: child.map(ControlService.shortID),
                cwd: title.map { root.appending(path: $0).path }, text: text,
                agent: title == nil ? nil : .codex, delegate: title.map { ControlDelegateOptions(title: $0) }
            )
            return await Task.detached {
                do { return try ControlClient.send(request, socketPath: socket) } catch { return .failure(error.localizedDescription) }
            }.value
        }

        func openParent(_ role: String) async -> Tab.ID {
            Snapshot.launchCommandOverride = command(role)
            let opened = store.openSession(.claude, cwd: root.appending(path: role).path, checkout: .main)
            Snapshot.launchCommandOverride = "/bin/false"
            guard let id = opened else { Snapshot.fail("FAIL could not open \(role)") }

            await wait("\(role) hosted and idle") {
                store.refreshLive()
                return marked("ready-\(role)") && store.tabs.first(where: { $0.id == id }).map { store.control.sessionState(of: $0) == "idle" && $0.isHosted } == true
            }
            return id
        }

        func openDelegate(_ role: String, as parent: Tab.ID) async -> Tab.ID {
            Snapshot.launchCommandOverride = command(role)
            let result = await call(.delegateTask, as: parent, text: "Work on \(role)", title: role)
            Snapshot.launchCommandOverride = "/bin/false"
            guard let id = store.tabs.first(where: { ControlService.shortID($0.id) == result.delegate?.delegateId })?.id else {
                Snapshot.fail("FAIL could not delegate \(role): \(result.error ?? "no tab")")
            }

            let socket = store.hostSocket(of: id)
            await wait("\(role) has a hosted tab") { socket.flatMap { SessionHost.probe(socketPath: $0) } != nil }
            return id
        }

        func wakes(for child: Tab.ID, status: DelegateStatus = .idle) -> Int {
            let log = root.appending(path: "parent.received")
            let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
            let id = ControlService.shortID(child)
            return text.split(separator: "\n").flatMap { line in
                let prompt = (try? JSONDecoder().decode(String.self, from: Data(line.utf8))) ?? ""
                return DelegatePolicy.results(in: prompt)
            }.count { $0.delegateId == id && $0.status == status }
        }

        func begin() async -> [String: Tab.ID] {
            let parent = await openParent("parent")
            let delivered = await openDelegate("delivered", as: parent)
            await wait("initial result reaches idle parent") { wakes(for: delivered) == 1 }
            let followUp = await call(.delegateSend, as: parent, to: delivered, text: "follow-up before restart")
            check("idle Codex accepts follow-up", followUp.succeeded)
            await wait("idle Codex follow-up reaches parent before restart") { wakes(for: delivered) == 2 }

            let takeover = await openDelegate("takeover", as: parent)
            await wait("takeover fixture starts") { store.delegateParent(of: takeover)?.id == parent }
            store.control.takeOver(takeover)
            await wait("takeover notice reaches parent") { wakes(for: takeover, status: .takenOver) == 1 }

            let cancelled = await openDelegate("cancelled", as: parent)
            let cancelledResult = await call(.delegateCancel, as: parent, to: cancelled)
            check("delegate_cancel closes the hosted tab", cancelledResult.delegate?.status == .cancelled && !store.tabs.contains { $0.id == cancelled })

            let orphanParent = await openParent("parent-missing")
            let orphan = await openDelegate("orphan", as: orphanParent)
            await wait("orphan fixture is working") { marked("working-orphan") }
            let parentTab = store.tabs.first { $0.id == parent }
            if let parentTab { _ = await store.control.submit("hold delivery", to: parentTab) }
            await wait("parent is busy before queueing result") {
                store.refreshLive()
                return parentTab.map { store.control.sessionState(of: $0) == "working" } == true
            }

            let queued = await openDelegate("queued", as: parent)
            await wait("finished result is queued while parent is busy") { store.control.wakeQueues[parent]?.contains { $0.child == queued } == true }
            let finished = await openDelegate("finished", as: parent)
            let running = await openDelegate("running", as: parent)
            let missing = await openDelegate("missing", as: parent)
            let unclaimed = await openDelegate("unclaimed", as: parent)
            await wait("fixtures are running at quit") {
                marked("launch-unclaimed") && ["finished", "running", "missing"].allSatisfy { marked("working-\($0)") }
            }
            check("delegate still has no session ID at quit", store.tabs.contains { $0.id == unclaimed && $0.sessionID == nil })
            check("queued result has not reached busy parent", wakes(for: queued) == 0)
            return [
                "parent": parent, "delivered": delivered, "takeover": takeover, "cancelled": cancelled, "orphanParent": orphanParent,
                "orphan": orphan, "queued": queued, "finished": finished, "running": running, "missing": missing, "unclaimed": unclaimed,
            ]
        }

        func verify(_ ids: [String: Tab.ID], afterRestart: Bool) async {
            let expected = ["parent", "delivered", "takeover", "cancelled", "orphanParent", "orphan", "queued", "finished", "running", "missing", "unclaimed"]
            guard expected.allSatisfy({ ids[$0] != nil }), let parent = ids["parent"], let running = ids["running"], let takeover = ids["takeover"],
                  let queued = ids["queued"], let delivered = ids["delivered"], let unclaimed = ids["unclaimed"], let missing = ids["missing"]
            else { Snapshot.fail("FAIL fixture IDs are missing") }

            check("parent and running delegate reattached under their previous IDs", [parent, running].allSatisfy { id in
                store.tabs.contains { $0.id == id && $0.isHosted }
            })
            if afterRestart {
                let restored = await call(.delegateStatus, as: parent, to: running)
                check("running delegate remains owned by parent (\(restored.error ?? "status returned"))", restored.delegate?.status.isRunning == true)
                check("read-only state and Take Over are restored", store.delegateParent(of: running)?.id == parent)
                store.activate(.tab(parent))
                store.setConversation(true)
                await wait("composer, cards and Tasks pane can see restored delegate") {
                    store.delegateStates[running]?.parentTab == parent && store.tasksForPane.contains { $0.id == running.uuidString }
                        && store.conversationModels[parent]?.pillTasks.contains { $0.id == running.uuidString } == true
                }
                check("unclaimed delegate retains its parent", store.delegateParent(of: unclaimed)?.id == parent && store.tabs.contains { $0.id == unclaimed && $0.sessionID == nil })
                check("queued result is still waiting for its parent", store.control.wakeQueues[parent]?.contains { $0.child == queued } == true && wakes(for: queued) == 0)
                mark("release-parent")
                mark("release-running")
                mark("claim-unclaimed")
                await wait("running, offline, queued and unclaimed delegates deliver once") {
                    ["running", "finished", "queued", "unclaimed"].allSatisfy { key in ids[key].map { wakes(for: $0) == 1 } == true }
                }
                await wait("missing running delegate produces one failure notice") { wakes(for: missing, status: .failed) == 1 }
                let followUp = await call(.delegateSend, as: parent, to: delivered, text: "follow-up after restart")
                check("delegate_send works after relaunch", followUp.succeeded)
                await wait("post-relaunch follow-up arrives once") { wakes(for: delivered) == 3 }
                let restoredStatus = await call(.delegateStatus, as: parent, to: running)
                check("delegate_status returns restored delegate result", restoredStatus.delegate?.status == .idle)
                let toStop = await call(.delegateSend, as: parent, to: queued, text: "hold-stop")
                check("restored delegate accepts a turn to stop", toStop.succeeded)
                await wait("restored delegate resumed") { store.delegateStates[queued]?.status == .working }
                store.stopDelegate(queued)
                await wait("Stop works on a restored delegate") { wakes(for: queued, status: .cancelled) == 1 && !store.tabs.contains { $0.id == queued } }
                store.control.takeOver(running)
                await wait("Take Over works on a restored delegate") { store.delegateParent(of: running) == nil && wakes(for: running, status: .takenOver) == 1 }
                if let finished = ids["finished"] {
                    let result = await call(.delegateCancel, as: parent, to: finished)
                    check("delegate_cancel works on a restored delegate", result.delegate?.status == .cancelled)
                }
            }

            let takenOver = await call(.delegateStatus, as: parent, to: takeover)
            check("taken-over delegate leaves the parent's control", takenOver.delegate?.status == .takenOver && store.delegateParent(of: takeover) == nil)
            let pruned = ids.filter { ["cancelled", "missing", "orphanParent"].contains($0.key) }.values
            check("cancelled and missing delegates were pruned", pruned.allSatisfy { store.control.delegates[$0] == nil })
            check("surviving orphan is independent", ids["orphan"].map { store.delegateParent(of: $0) == nil && store.control.delegates[$0] == nil } == true)
            check("delivered wakes are never replayed", wakes(for: delivered) == 3 && wakes(for: queued) == 1 && wakes(for: takeover, status: .takenOver) == 1 && wakes(for: missing, status: .failed) == 1)
            check("completed delegates each have one result", ["running", "finished", "unclaimed"].allSatisfy { role in
                ids[role].map { wakes(for: $0) == 1 } == true
            })
        }

        func verifyReboot(_ ids: [String: Tab.ID], saved: [Store.SavedTab]) {
            guard let takenOver = ids["running"], let takenOverSession = saved.first(where: { $0.id == takenOver })?.sessionID,
                  let delegate = ids["unclaimed"], let delegateSession = saved.first(where: { $0.id == delegate })?.sessionID,
                  let parent = ids["parent"], let parentSession = saved.first(where: { $0.id == parent })?.sessionID else {
                Snapshot.fail("FAIL fixture sessions missing before reboot")
            }

            let reopened = store.tab(forSession: takenOverSession).map { $0.id != takenOver && store.delegateParent(of: $0.id) == nil } == true
            let delegateRetained = store.tab(forSession: delegateSession) == nil && store.isDelegate(delegateSession) && store.parentLinks[delegateSession] == parentSession
            print("\(reopened ? "PASS" : "FAIL") reboot reopens the taken-over session as an independent tab")
            print("\(delegateRetained ? "PASS" : "FAIL") reboot keeps the departed delegate's link and identity")
            if !reopened || !delegateRetained { Snapshot.fail("FAIL reboot restoration") }
        }
    }

    static func captureHostedDelegates(mode: String, store: Store, window: NSWindow, output: URL) async -> Never {
        let defaults = UserDefaults.standard
        let appHome = FileManager.default.homeDirectoryForCurrentUser
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], home.hasPrefix("/private/tmp/"),
              appHome.resolvingSymlinksInPath().path == URL(filePath: home).resolvingSymlinksInPath().path,
              Store.hostsDirectory.hasPrefix(appHome.path + "/"), ControlService.isIsolated, ControlService.directory.hasPrefix(home + "/"),
              let folder = defaults.string(forKey: "snapshotHostedDelegatesFolder"), folder.hasPrefix(home + "/"),
              let script = defaults.string(forKey: "snapshotHostedDelegatesScript"), FileManager.default.isReadableFile(atPath: script),
              defaults.bool(forKey: GeneralSettings.keepsSessionsRunningKey), Store.isEnabled(.codex) else {
            fail("FAIL hosted delegate probe requires an isolated temporary home, control directory, fixture folder and script")
        }

        let root = URL(filePath: folder)
        let proof = HostedDelegateProbe(store: store, root: root, script: script)
        if mode == "delegates-quit" {
            store.control.submittingWakes.insert(UUID())
            print("requesting quit with a stuck wake submission")
            fflush(stdout)
            NSApp.terminate(nil)
            while true { try? await Task.sleep(for: .seconds(1)) }
        }

        let idsFile = root.appending(path: "ids.json")
        store.persistsTabs = true
        store.control.update()
        let saved = mode == "delegates-reboot" ? store.savedTabs() : []
        launchCommandOverride = mode == "delegates-reboot" ? "/bin/cat" : "/bin/false"
        store.isRestoringTabs = true
        await store.probeSavedHosts()
        store.refresh()
        await store.waitForScan()
        await store.restoreOpenTabs()
        store.isRestoringTabs = false
        store.saveOpenTabs()
        if mode == "delegates-start" {
            let ids = await proof.begin()
            do {
                try JSONEncoder().encode(ids).write(to: idsFile)
            } catch {
                fail("FAIL could not save fixture IDs: \(error)")
            }
        } else {
            guard let data = try? Data(contentsOf: idsFile), let ids = try? JSONDecoder().decode([String: Tab.ID].self, from: data) else { fail("FAIL no fixture IDs") }

            if mode == "delegates-reboot" {
                proof.verifyReboot(ids, saved: saved)
            } else {
                if mode == "delegates-verify" { try? await Task.sleep(for: .seconds(7)) }
                await proof.verify(ids, afterRestart: mode == "delegates-resume")
            }
        }

        if let shot = image(of: window), let png = NSBitmapImageRep(cgImage: shot).representation(using: .png, properties: [:]) { try? png.write(to: output) }
        store.saveOpenTabs()
        defaults.synchronize()
        NSApp.terminate(nil)
        while true { try? await Task.sleep(for: .seconds(1)) }
    }
}
#endif
