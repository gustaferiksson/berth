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
        let status: String?
        let error: String?

        var endsTurn: Bool {
            if type == "GENERIC" {
                return status == "CANCELED" || status == "ERROR" && error?.contains("user denied permission") == true
            }

            return type == "PLANNER_RESPONSE" && content?.isEmpty == false && toolCalls?.isEmpty != false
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
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return completeTail().reversed().lazy.compactMap { try? decoder.decode(Step.self, from: $0) }.first?.endsTurn == true
    }

    func completeTail() -> [Data] {
        guard size > 0, let handle = try? FileHandle(forReadingFrom: url) else { return [] }

        defer { try? handle.close() }
        let start = max(0, size - Transcript.tailBytes)
        let offset = max(0, start - 1)
        let newline = UInt8(ascii: "\n")
        guard (try? handle.seek(toOffset: UInt64(offset))) != nil,
              let data = try? handle.read(upToCount: size - offset),
              let lastNewline = data.lastIndex(of: newline)
        else { return [] }

        let first = start > 0 ? (data.firstIndex(of: newline) ?? lastNewline) + 1 : data.startIndex
        guard first < lastNewline else { return [] }

        return data[first..<lastNewline].split(separator: newline)
    }
}
