import Foundation

extension Transcript {
    static func referencedPullRequests(in data: Data, dropFirst: Bool) -> [PullRequestLink] {
        let has = { (line: Data, text: String) in line.range(of: Data(text.utf8)) != nil }
        let inputKeys = ["Bash": "command", "REPL": "code", "WebFetch": "url"]
        return data.split(separator: UInt8(ascii: "\n")).dropFirst(dropFirst ? 1 : 0)
            .filter { has($0, #""type":"tool_use""#) && (has($0, "gh pr") || has($0, "/pull/")) }
            .compactMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
            .flatMap { ($0["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? [] }
            .flatMap { block -> [PullRequestLink] in
                guard block["type"] as? String == "tool_use", let key = (block["name"] as? String).flatMap({ inputKeys[$0] }),
                      let text = (block["input"] as? [String: Any])?[key] as? String
                else { return [] }

                return PullRequestCommand.links(in: text)
            }
    }
}
