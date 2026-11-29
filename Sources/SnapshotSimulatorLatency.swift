#if DEBUG
import BerthCore
import CoreGraphics
import Darwin
import Foundation

extension Snapshot {
    static func captureSimulatorLatency(store: Store) async {
        let defaults = UserDefaults.standard
        let realHome = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) }
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], !home.isEmpty, home != realHome, !store.persistsTabs,
              let udid = defaults.string(forKey: "snapshotSimulatorUDID")
        else { fail("-snapshotSimulatorLatency needs a temporary CFFIXED_USER_HOME, persistsTabs off and -snapshotSimulatorUDID") }
        guard let tapX = Double(defaults.string(forKey: "snapshotSimulatorTapX") ?? "108"),
              let tapY = Double(defaults.string(forKey: "snapshotSimulatorTapY") ?? "183"),
              let rounds = Int(defaults.string(forKey: "snapshotSimulatorRounds") ?? "5"), rounds > 0
        else { fail("pass numeric tap coordinates and a positive number of rounds") }

        let model = store.simulator
        await model.detect()
        await model.refresh()
        guard let axePath = model.axePath else { fail("simulator latency needs AXe") }
        guard model.devices.contains(where: { $0.udid == udid && $0.isBooted }) else { fail("simulator \(udid) must exist and be booted") }

        let session = UUID()
        store.openShell(cwd: home, command: "exec cat", id: session)
        store.tabs = store.tabs.map { $0.id == session ? Tab(id: session, kind: .claude, cwd: home, sessionID: session.uuidString, terminal: $0.terminal) : $0 }
        model.pick(udid: udid, for: session.uuidString)

        var loadedSize = await model.loadScreenSize(of: udid)
        for _ in 0..<6 where loadedSize == nil {
            try? await Task.sleep(for: .seconds(10))
            loadedSize = await model.loadScreenSize(of: udid)
        }
        guard let screenSize = loadedSize else { fail("AXe could not read the screen size for \(udid)") }

        let tap = CGPoint(x: tapX, y: tapY)
        let swipeStart = CGPoint(x: 200, y: 650)
        let swipeEnd = CGPoint(x: 200, y: 300)
        guard [tap, swipeStart, swipeEnd].allSatisfy({ SimulatorScreen.deviceTap(viewPoint: $0, viewSize: screenSize, screenPoints: screenSize) != nil })
        else { fail("tap and swipe points must fit the \(screenSize.width)x\(screenSize.height) point screen") }

        let sink = SimulatorFrameSink()
        let stream = SimulatorStream()
        var frames: [ContinuousClock.Instant] = []
        sink.onFrame = { image in
            if image != nil { frames.append(.now) }
        }
        let firstFrameDeadline = ContinuousClock.now + .seconds(20)
        let streaming = Task { await stream.run(executable: axePath, udid: udid, sink: sink) }
        model.axe.warmUp(executable: axePath, udid: udid)

        func resetHome() async throws(SimulatorError) {
            if case let .failure(error) = await model.runAxe(udid: udid, arguments: ["button", "home", "--udid", udid]) { throw error }
            try? await Task.sleep(for: .seconds(2))
        }

        func inputCompletion(after returned: ContinuousClock.Instant) async throws(SimulatorError) -> ContinuousClock.Instant {
            let deadline = returned + .seconds(30)
            while model.isSendingInput, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
            let finished = ContinuousClock.now
            guard !model.isSendingInput else { throw SimulatorError("simulator input did not finish within 30 seconds after send returned") }

            if let error = model.errorMessage { throw SimulatorError(error) }

            return finished
        }

        func statistics(_ values: [Double]) -> String {
            let sorted = values.sorted()
            guard let minimum = sorted.first, let maximum = sorted.last else { return "none" }

            let median = (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
            return String(format: "min=%.1f,median=%.1f,max=%.1f", minimum, median, maximum)
        }

        func measure() async throws(SimulatorError) -> [String] {
            while frames.isEmpty, ContinuousClock.now < firstFrameDeadline { try? await Task.sleep(for: .milliseconds(50)) }
            guard let firstFrame = frames.first, firstFrame <= firstFrameDeadline else { throw SimulatorError("no simulator frame arrived within 20 seconds") }

            let received = stream.received
            let decoded = stream.decoded
            let idleStart = ContinuousClock.now
            try? await Task.sleep(until: idleStart + .seconds(6), clock: .continuous)
            let idleSeconds = (ContinuousClock.now - idleStart) / .seconds(1)
            let fps = String(format: "receivedFPS=%.2f decodedFPS=%.2f", Double(stream.received - received) / idleSeconds, Double(stream.decoded - decoded) / idleSeconds)
            print("idle \(fps)")

            var summary = ["summary idle \(fps)"]
            for gesture in [(name: "tap", start: tap, end: tap), (name: "swipe", start: swipeStart, end: swipeEnd)] {
                var axeTimes: [Double] = []
                var frameTimes: [Double] = []
                for round in 1...rounds {
                    try await resetHome()
                    let frameIndex = frames.endIndex
                    let started = ContinuousClock.now
                    await model.send(pointerFrom: gesture.start, to: gesture.end, in: screenSize, device: udid)
                    let returned = ContinuousClock.now
                    let finished = try await inputCompletion(after: returned)
                    let frameDeadline = returned + .seconds(10)
                    var first = frames[frameIndex...].first { $0 > started }
                    while first == nil, ContinuousClock.now < frameDeadline {
                        try? await Task.sleep(for: .milliseconds(50))
                        first = frames[frameIndex...].first { $0 > started }
                    }
                    let axeMs = (finished - started) / .milliseconds(1)
                    let frameMs = first.flatMap { $0 <= frameDeadline ? ($0 - started) / .milliseconds(1) : nil }
                    axeTimes.append(axeMs)
                    if let frameMs { frameTimes.append(frameMs) }
                    let frameText = frameMs.map { String(format: "%.1f", $0) } ?? "none"
                    print("\(gesture.name) round \(round) axeMs=\(String(format: "%.1f", axeMs)) frameMs=\(frameText)")
                }
                summary.append("summary \(gesture.name) axeMs[\(statistics(axeTimes))] frameMs[\(statistics(frameTimes))]")
            }

            try await resetHome()
            let burstStart = ContinuousClock.now
            let taps = (0..<3).map { _ in Task { await model.send(pointerFrom: tap, to: tap, in: screenSize, device: udid) } }
            for task in taps { await task.value }
            let burstEnd = try await inputCompletion(after: .now)
            let burstMs = (burstEnd - burstStart) / .milliseconds(1)
            print("burst taps=3 axeMs=\(String(format: "%.1f", burstMs))")
            summary.append("summary burst axeMs[\(statistics([burstMs]))]")
            return summary
        }

        let result: Result<[String], SimulatorError>
        do throws(SimulatorError) {
            result = try await .success(measure())
        } catch {
            result = .failure(error)
        }
        streaming.cancel()
        model.axe.coolDown(udid: udid)
        let streamReason = await streaming.value
        try? await Task.sleep(for: .seconds(1.5))
        let leftover = await SimctlRunner.run(executable: "/usr/bin/pgrep", arguments: ["-P", String(getpid()), "-f", "stream-video --udid \(udid)"])
        guard leftover.status == 1 else { fail("could not confirm that the stream process stopped (pgrep \(leftover.status)) \(leftover.output)") }

        switch result {
        case let .success(summary):
            if let streamReason { fail(streamReason) }
            for line in summary { print(line) }

        case let .failure(error):
            fail(error.message)
        }
        store.isTerminating = true
        ProcessAncestry.hangUpDescendants()
        exit(0)
    }
}
#endif
