import Foundation

public struct HandoffLink: Codable, Equatable, Sendable {
    public let source: Agent
    public let sessionID: String
    public let title: String?

    public init(source: Agent, sessionID: String, title: String? = nil) {
        self.source = source
        self.sessionID = sessionID
        self.title = title
    }
}

public enum Handoff {
    public static let budgetBytes = 64 * 1024
    public static let openTag = "<berth_handoff>"
    public static let closeTag = "</berth_handoff>"

    static let itemBytes = 6 * 1024
    static let blocks = [(openTag, closeTag), (DelegatePolicy.openTag, DelegatePolicy.closeTag), (DelegatePolicy.resultOpenTag, DelegatePolicy.resultCloseTag)]
    static let omittedLines = 40

    struct Item {
        let label: String
        let text: String
        let role: Role
    }

    enum Role {
        case user, assistant, detail
    }

    public static func prompt(for message: String, turns: [Turn], source: Agent, sessionID: String, transcript: URL?, hasEarlier: Bool = false, budget: Int = budgetBytes) -> String {
        context(turns: turns, source: source, sessionID: sessionID, transcript: transcript, hasEarlier: hasEarlier, budget: budget) + "\n\n" + message
    }

    // A target harness's transcript keeps the whole prompt, so the leading Berth blocks are split off again to show only what the user typed.
    public static func message(in prompt: String) -> String {
        var rest = prompt
        while let block = blocks.first(where: { rest.hasPrefix($0.0) }), let close = rest.range(of: block.1) {
            rest = String(rest[close.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return rest
    }

    // A harness may record a title cut from the raw first prompt (Codex's thread_name), so a title opening a Berth block is no title.
    public static func startsWithBlock(_ title: String) -> Bool {
        blocks.contains { title.hasPrefix($0.0) }
    }

    public static func context(turns: [Turn], source: Agent, sessionID: String, transcript: URL?, hasEarlier: Bool = false, budget: Int = budgetBytes) -> String {
        let items = items(in: turns)
        let header = [
            openTag,
            "The user is continuing a \(source.harness.name) conversation here. The bounded history below is not a summary: it holds the first and latest messages, then as much recent text as fits.",
            "Source harness: \(source.harness.name)",
            "Source session: \(sessionID)",
            transcript.map { "Source transcript: \($0.path)" },
            "Images and attachments were not carried over.",
        ].compactMap(\.self).joined(separator: "\n")
        let footer = closeTag
        var remaining = budget - header.utf8.count - footer.utf8.count - 1024
        var chosen = Set<Int>()
        let mandatory = [items.firstIndex { $0.role == .user }, items.lastIndex { $0.role == .user }, items.lastIndex { $0.role == .assistant }].compactMap(\.self)
        for index in mandatory + items.indices.reversed() where !chosen.contains(index) {
            let cost = items[index].text.utf8.count + items[index].label.utf8.count + 8
            guard cost <= remaining else { continue }

            chosen.insert(index)
            remaining -= cost
        }
        let included = items.indices.filter(chosen.contains).map { "[\(items[$0].label)]\n\(items[$0].text)" }
        let omitted = items.indices.filter { !chosen.contains($0) }.map { items[$0].label }
        let omittedBlock = omitted.isEmpty && !hasEarlier ? [] : [
            "Omitted, read the source transcript for these:",
            ((hasEarlier ? ["- turns before turn 1 were not read"] : []) + omitted.prefix(omittedLines).map { "- \($0)" } + (omitted.count > omittedLines ? ["- and \(omitted.count - omittedLines) more"] : [])).joined(separator: "\n"),
        ]
        return ([header] + included + omittedBlock + [footer]).joined(separator: "\n\n")
    }

    static func items(in turns: [Turn]) -> [Item] {
        var items: [Item] = []
        for (offset, turn) in turns.enumerated() where !turn.isCompaction {
            let number = offset + 1
            if let prompt = turn.prompt, prompt.name != "bash", prompt.name != "slash", !prompt.text.isEmpty {
                items.append(Item(label: "turn \(number) user", text: capped(prompt.text), role: .user))
            }
            var replies = 0
            for part in turn.parts {
                switch part {
                case let .reply(entry):
                    replies += 1
                    items.append(Item(label: "turn \(number) assistant\(replies > 1 ? " \(replies)" : "")", text: capped(entry.text), role: .assistant))

                case let .work(calls), let .cards(calls):
                    for call in calls where call.kind == .command && call.result?.isError == true {
                        let command = call.use.command.map { String($0.prefix(300)) } ?? call.subject
                        items.append(Item(label: "turn \(number) failed command", text: capped("\(command)\n\(call.result?.text ?? "")"), role: .detail))
                    }
                    for call in calls where call.kind == .todo {
                        items.append(Item(label: "turn \(number) plan", text: capped(call.use.text), role: .detail))
                    }
                }
            }
            if let paths = turn.fileChanges?.paths, !paths.isEmpty {
                items.append(Item(label: "turn \(number) changed files", text: capped(paths.joined(separator: "\n")), role: .detail))
            }
        }
        return items
    }

    private static func capped(_ text: String) -> String {
        guard text.utf8.count > itemBytes else { return text }

        return String(decoding: Array(text.utf8.prefix(itemBytes)), as: UTF8.self) + "\n[Cut, \(text.utf8.count - itemBytes) more bytes in the transcript]"
    }
}
