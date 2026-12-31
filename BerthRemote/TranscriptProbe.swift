#if DEBUG
import SwiftUI
import UIKit

/// Replays the server messages of a long session and samples the transcript's pixels, counting the times it shows nothing.
@MainActor
final class TranscriptProbe {
    private struct Generator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state >> 16 ^ state << 32
        }
    }

    private struct Step {
        let name: String
        var samples = 0
        var blankSamples = 0
        var shownAfter: Int?
        var longestBlank = 0
        var endsBlank = false
        var longestGap = 0
        var distanceFromBottom = 0
        var isMoved = false
    }

    private let client: RemoteClient
    private let folder = URL.temporaryDirectory
    private var random = Generator(state: 1)
    private var steps: [Step] = []
    private var savedImages = 0
    private var blankSince: ContinuousClock.Instant?
    private var nextID = 0
    private static let readingSteps: Set = ["scroll up", "reply while reading", "show earlier"]

    private init(client: RemoteClient) {
        self.client = client
    }

    static func runIfRequested(client: RemoteClient) async {
        let rounds = UserDefaults.standard.integer(forKey: "snapshotTranscriptProbe")
        guard rounds > 0 else { return }

        let probe = TranscriptProbe(client: client)
        let first = UserDefaults.standard.integer(forKey: "snapshotTranscriptProbeSeed")
        for round in first..<first + rounds {
            probe.random = Generator(state: UInt64(round + 1) &* 7919)
            await probe.run(round: round)
        }
        print("transcript probe: \(rounds) rounds, \(probe.steps.count) steps, \(probe.steps.count { $0.samples > 0 }) sampled, longest main thread gap \(probe.steps.map(\.longestGap).max() ?? 0) ms")
        for (name, group) in Dictionary(grouping: probe.steps, by: \.name).sorted(by: { $0.key < $1.key }) + [("all", probe.steps)] {
            print("  \(name): \(group.count { $0.blankSamples > 0 }) blank in any sample, \(group.count { $0.longestBlank >= 100 }) for 100 ms or more, \(group.count { $0.longestBlank >= 300 }) for 300 ms or more, \(group.count { $0.endsBlank }) blank at the end, \(group.count { !readingSteps.contains($0.name) && $0.distanceFromBottom > 2 }) not at the bottom, \(group.count(where: \.isMoved)) moved, of \(group.count), shown after \(group.compactMap(\.shownAfter).max() ?? 0) ms at most")
        }
        exit(0)
    }

    private func run(round: Int) async {
        let id = "probe-\(round)"
        var entries = transcript(turns: Int.random(in: 4...40, using: &random))
        show(id, status: Bool.random(using: &random) ? "busy" : "idle")
        RemoteMacs.shared.openedSessionID = id
        try? await Task.sleep(for: .milliseconds(Int.random(in: 50...600, using: &random)))
        send(entries, isContinuation: false, to: id)
        await observe("open", round: round)

        RemoteMacs.shared.openedSessionID = "demo"
        try? await Task.sleep(for: .milliseconds(900))
        RemoteMacs.shared.openedSessionID = id
        try? await Task.sleep(for: .milliseconds(200))
        send(entries, isContinuation: false, to: id)
        await observe("reopen", round: round)

        composer?.becomeFirstResponder()
        await observe("keyboard", round: round, for: 1)
        entries += await prompt(id, name: "send", round: round)

        scrollView.map { $0.setContentOffset(CGPoint(x: 0, y: max(-$0.adjustedContentInset.top, $0.contentOffset.y - $0.bounds.height * CGFloat(Int.random(in: 1...8, using: &random)))), animated: false) }
        await observe("scroll up", round: round, for: 1)
        entries += await prompt(id, name: "send scrolled up", round: round)

        client.demoDrop()
        try? await Task.sleep(for: .milliseconds(700))
        show(id, status: "idle")
        entries = Array(entries.drop { $0.kind != .prompt || $0.id == entries.first?.id }) + work(steps: 6)
        send(entries, isContinuation: false, to: id)
        await observe("reconnect", round: round)

        composer?.resignFirstResponder()
        await observe("keyboard down", round: round, for: 1)
        if composer?.isFirstResponder == true { print("transcript probe: round \(round) keyboard down: the keyboard came back") }
        let call = RemoteEntry(id: newID(), kind: .toolUse, text: "", toolID: newID(), name: "Bash", command: "swift test --filter FeedTests", date: .now)
        send([call], isContinuation: true, to: id)
        show(id, status: "waiting")
        await observe("approval", round: round, for: 1)
        show(id, status: "busy")
        send([RemoteEntry(id: newID(), kind: .toolResult, text: "12 tests passed", toolID: call.toolID, date: .now)], isContinuation: true, to: id, tasks: [RemoteTask(id: "shell", kind: RemoteTask.shell, title: "Watch the build", started: .now, command: "npm run watch")])
        await observe("running strip", round: round, for: 1)
        await read(id, round: round)
    }

    private func read(_ id: String, round: Int) async {
        show(id, status: "idle")
        let entries = transcript(turns: 12)
        client.demoApply(.transcript(sessionID: id, entries: Array(entries.dropFirst()), isContinuation: false, queued: [], dequeued: nil, activity: RemoteActivity(tasks: [], context: nil), earlierStart: 1))
        await observe("resent", round: round, for: 1)
        scrollView.map { $0.setContentOffset(CGPoint(x: 0, y: max(-$0.adjustedContentInset.top, $0.contentOffset.y - $0.bounds.height * 2)), animated: false) }
        await observe("scroll up", round: round, for: 1)
        await observeStill("reply while reading", round: round) {
            send([RemoteEntry(id: newID(), kind: .prompt, text: sentences(2), date: .now), reply(blocks: 4)], isContinuation: true, to: id)
        }
        scrollView.map { $0.setContentOffset(CGPoint(x: 0, y: -$0.adjustedContentInset.top), animated: false) }
        await observe("scroll up", round: round, for: 1)
        await observeStill("show earlier", round: round) {
            client.demoApply(.earlier(sessionID: id, before: 1, entries: transcript(turns: 6) + entries.prefix(1), start: nil))
        }
        var isStuck = false
        while let scrollView, !isStuck, scrollView.contentOffset.y + 1 < scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.height {
            let offset = scrollView.contentOffset.y
            scrollView.contentOffset.y += 1 / 3
            scrollView.layoutIfNeeded()
            isStuck = scrollView.contentOffset.y <= offset
        }
        await observe("scroll down slowly", round: round, for: 1)
    }

    private func observeStill(_ name: String, round: Int, change: () -> Void) async {
        let before = capture().flatMap(pixels)
        change()
        await observe(name, round: round, for: 1)
        guard let before, let after = capture().flatMap(pixels), before.count == after.count, !steps.isEmpty else { return }

        let start = before.count / 3
        steps[steps.count - 1].isMoved = zip(before[start...], after[start...]).count { abs(Int($0) - Int($1)) > 24 } > before.count / 200
    }

    private func prompt(_ id: String, name: String, round: Int) async -> [RemoteEntry] {
        let text = "Follow-up \(newID()): \(sentences(Int.random(in: 1...6, using: &random)))"
        client.demoSend(text, to: id)
        await observe(name, round: round, for: 0.6)
        show(id, status: "busy")
        await observe(name, round: round, for: 0.6)
        var sent = [RemoteEntry(id: newID(), kind: .prompt, text: text, date: .now)]
        send(sent, isContinuation: true, to: id)
        for _ in 0..<4 {
            let chunk = work(steps: Int.random(in: 1...4, using: &random))
            sent += chunk
            send(chunk, isContinuation: true, to: id)
            await observe(name, round: round, for: 0.4)
        }
        show(id, status: "idle")
        await observe("\(name), turn ends", round: round)
        return sent
    }

    private func show(_ id: String, status: String) {
        let isWaiting = status == "waiting"
        let session = RemoteSession(id: id, title: "Refine the activity feed", folder: "/Projects/fieldnotes", branch: "main", lastActivity: .now, status: status, waitingFor: isWaiting ? "permission prompt" : nil, waitingSince: isWaiting ? Date.now.timeIntervalSince1970 * 1000 : nil, isOpen: true, isLocked: false, agent: .legacyClaude)
        let demo = client.groups.flatMap(\.sessions).filter { $0.id == "demo" }
        client.demoApply(.sessions(groups: [RemoteGroup(id: "recent:active", title: "Active", sessions: demo + [session])], folders: [], features: client.features.filter { $0 != RemoteHistoryFeature.name } + [RemoteHistoryFeature.name]))
    }

    private func send(_ entries: [RemoteEntry], isContinuation: Bool, to id: String, tasks: [RemoteTask] = []) {
        client.demoApply(.transcript(sessionID: id, entries: entries, isContinuation: isContinuation, queued: [], dequeued: nil, activity: RemoteActivity(tasks: tasks, context: nil), earlierStart: nil))
    }

    private func observe(_ name: String, round: Int, for seconds: Double = 2) async {
        var step = Step(name: name)
        let start = ContinuousClock.now
        var last = start
        while ContinuousClock.now - start < .seconds(seconds) {
            try? await Task.sleep(for: .milliseconds(80))
            let now = ContinuousClock.now
            step.longestGap = max(step.longestGap, Int((now - last) / .milliseconds(1)))
            last = now
            guard let image = capture() else { continue }

            step.samples += 1
            step.endsBlank = isBlank(image)
            guard step.endsBlank else {
                step.shownAfter = step.shownAfter ?? Int((now - start) / .milliseconds(1))
                blankSince = nil
                continue
            }

            step.blankSamples += 1
            blankSince = blankSince ?? now
            let duration = blankSince.map { Int((now - $0) / .milliseconds(1)) } ?? 0
            if duration >= 100, step.longestBlank < 100, savedImages < 20 {
                savedImages += 1
                try? UIImage(cgImage: image).pngData()?.write(to: folder.appending(path: "blank-\(round)-\(name.replacing(" ", with: "-")).png"))
            }
            step.longestBlank = max(step.longestBlank, duration)
        }
        step.distanceFromBottom = scrollView.map { Int($0.contentSize.height + $0.adjustedContentInset.bottom - $0.bounds.height - $0.contentOffset.y) } ?? 0
        steps.append(step)
        guard step.longestBlank >= 100 || step.longestGap >= 1000 || step.distanceFromBottom > 2 && !Self.readingSteps.contains(name) else { return }

        let scroll = scrollView.map { "offset \(Int($0.contentOffset.y)) content \(Int($0.contentSize.height)) height \(Int($0.bounds.height)) insets \(Int($0.adjustedContentInset.top)) \(Int($0.adjustedContentInset.bottom))" } ?? "no scroll view"
        print("transcript probe: round \(round) \(name): blank \(step.longestBlank) ms\(step.endsBlank ? ", still blank" : ""), longest gap \(step.longestGap) ms, \(step.distanceFromBottom) pt from the bottom, \(scroll)")
    }

    private var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }

    private func views<View: UIView>(_: View.Type) -> [View] {
        var found: [View] = []
        var queue: [UIView] = window.map { [$0] } ?? []
        while let view = queue.popLast() {
            if let match = view as? View { found.append(match) }
            queue += view.subviews
        }
        return found
    }

    private var composer: UITextView? { views(UITextView.self).first(where: \.isEditable) }

    private var scrollView: UIScrollView? {
        views(UIScrollView.self).first { view in
            !(view is UITextView || view is UICollectionView) && view.bounds.height > 300 && !sequence(first: view.superview, next: { $0?.superview }).contains { $0 is UIScrollView }
        }
    }

    private func capture() -> CGImage? {
        guard let window, let scrollView else { return nil }

        let frame = scrollView.convert(scrollView.bounds, to: window)
        let top = frame.minY + scrollView.adjustedContentInset.top + 8
        let bottom = frame.maxY - scrollView.adjustedContentInset.bottom - 60
        guard bottom - top > 60 else { return nil }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 0.5
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: window.bounds.width, height: bottom - top), format: format).image { _ in
            window.drawHierarchy(in: window.bounds.offsetBy(dx: 0, dy: -top), afterScreenUpdates: false)
        }.cgImage
    }

    private func pixels(_ image: CGImage) -> [UInt8]? {
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }

        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.data.map { Array(UnsafeRawBufferPointer(start: $0, count: image.width * image.height)) }
    }

    private func isBlank(_ image: CGImage) -> Bool {
        guard let pixels = pixels(image), let background = pixels.first else { return false }

        return pixels.count { abs(Int($0) - Int(background)) > 12 } < pixels.count / 1000
    }

    private func newID() -> String {
        nextID += 1
        return "e\(nextID)"
    }

    private func sentences(_ count: Int) -> String {
        let choices = ["The feed keys every row by its **entry ID**, so inserting at the top keeps the visible rows.", "Check `FeedRow.swift` for the anchor logic.", "The tide chart draws its labels twice when the harbor changes.", "Nothing else reads the old height table.", "The export writes one row per journal entry and skips the drafts, which is what the archive expects."]
        return (0..<count).map { _ in choices.randomElement(using: &random) ?? "" }.joined(separator: " ")
    }

    private func reply(blocks: Int) -> RemoteEntry {
        let text = (0..<blocks).map { index in
            switch Int.random(in: 0..<8, using: &random) {
            case 0: "## Part \(index)"
            case 1: (1...Int.random(in: 2...9, using: &random)).map { "- Check \($0): \(sentences(1))" }.joined(separator: "\n")
            case 2: "```swift\n\((0..<Int.random(in: 3...60, using: &random)).map { "let row\($0) = entries[\($0)].id" }.joined(separator: "\n"))\n```"
            case 3: "| Row | Height |\n|---|---|\n" + (0..<Int.random(in: 2...12, using: &random)).map { "| \($0) | \($0 * 44) |" }.joined(separator: "\n")
            default: sentences(Int.random(in: 1...7, using: &random))
            }
        }
        return RemoteEntry(id: newID(), kind: .reply, text: text.joined(separator: "\n\n"), date: .now)
    }

    private func work(steps: Int) -> [RemoteEntry] {
        (0..<steps).flatMap { _ -> [RemoteEntry] in
            let tool = newID()
            let isEdit = Bool.random(using: &random)
            let use = isEdit
                ? RemoteEntry(id: newID(), kind: .toolUse, text: "", toolID: tool, name: "Edit", filePath: "/Projects/fieldnotes/Sources/Feed/FeedRow.swift", oldText: "let id = index", newText: "let id = entry.id", date: .now)
                : RemoteEntry(id: newID(), kind: .toolUse, text: "", toolID: tool, name: "Bash", command: "swift test --filter FeedTests", date: .now)
            let calls = [use, RemoteEntry(id: newID(), kind: .toolResult, text: "12 tests passed", toolID: tool, date: .now)]
            return Int.random(in: 0..<3, using: &random) == 0 ? calls : [reply(blocks: Int.random(in: 1...4, using: &random))] + calls
        }
    }

    private func transcript(turns: Int) -> [RemoteEntry] {
        (0..<turns).flatMap { index -> [RemoteEntry] in
            let size = Int.random(in: 0..<10, using: &random)
            let steps = size < 5 ? size : Int.random(in: 5...40, using: &random)
            let prompt = RemoteEntry(id: newID(), kind: .prompt, text: "Turn \(index): \(sentences(Int.random(in: 1...5, using: &random)))", date: .now.addingTimeInterval(Double(index - turns) * 600))
            return [prompt] + work(steps: steps) + [reply(blocks: size == 9 ? 40 : Int.random(in: 1...8, using: &random))]
        }
    }
}
#endif
