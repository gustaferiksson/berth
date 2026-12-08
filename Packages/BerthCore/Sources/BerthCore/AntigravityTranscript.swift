import Foundation

struct AntigravityTranscript: Equatable, Sendable {
    let url: URL
    let modified: Date
    let size: Int

    init?(_ url: URL) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let modified = attributes[.modificationDate] as? Date, let size = (attributes[.size] as? NSNumber)?.intValue
        else { return nil }

        self.url = url
        self.modified = modified
        self.size = size
    }

    private struct Step: Decodable {
        struct ToolCall: Decodable {}

        let type: String
        let content: String?
        let toolCalls: [ToolCall]?

        var endsTurn: Bool {
            type == "PLANNER_RESPONSE" && content?.isEmpty == false && toolCalls?.isEmpty != false
        }
    }

    func firstPrompt() -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }

        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: Transcript.headBytes) else { return nil }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        let complete = size > data.count ? lines.dropLast() : lines[...]
        guard let step = complete.lazy.compactMap({ try? decoder.decode(Step.self, from: Data($0)) }).first(where: { $0.type == "USER_INPUT" }),
              let content = step.content, let open = content.range(of: "<USER_REQUEST>"),
              let close = content.range(of: "</USER_REQUEST>", range: open.upperBound..<content.endIndex)
        else { return nil }

        let prompt = content[open.upperBound..<close.lowerBound]
        return prompt.allSatisfy(\.isWhitespace) ? nil : String(prompt)
    }

    func lastStepEndsTurn() -> Bool {
        guard size > 0, let handle = try? FileHandle(forReadingFrom: url) else { return false }

        defer { try? handle.close() }
        let start = max(0, size - Transcript.tailBytes)
        let newline = UInt8(ascii: "\n")
        guard (try? handle.seek(toOffset: UInt64(start))) != nil,
              let data = try? handle.read(upToCount: size - start),
              let lastNewline = data.lastIndex(of: newline)
        else { return false }

        let lines = data[..<lastNewline].split(separator: newline, omittingEmptySubsequences: false)
        let complete = start > 0 && data.first != UInt8(ascii: "{") ? lines.dropFirst() : lines[...]
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return complete.reversed().lazy.compactMap { try? decoder.decode(Step.self, from: Data($0)) }.first?.endsTurn == true
    }
}
