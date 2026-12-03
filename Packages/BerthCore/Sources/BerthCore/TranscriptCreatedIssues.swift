import Foundation

extension Transcript {
    static func createdIssues(in data: Data, dropFirst: Bool) -> [IssueRef] {
        let lines = data.split(separator: UInt8(ascii: "\n")).dropFirst(dropFirst ? 1 : 0)
        let has = { (line: Data, text: String) in line.range(of: Data(text.utf8)) != nil }
        let objects = { (lines: [Data]) in lines.compactMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } }
        let blocks = { (object: [String: Any]) in (object["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? [] }

        let creators = lines.filter { has($0, #""type":"tool_use""#) && (has($0, "gh issue create") || has($0, "create_issue")) }
        let ids = Set(objects(Array(creators)).flatMap(blocks).compactMap { block -> String? in
            guard block["type"] as? String == "tool_use", let name = block["name"] as? String else { return nil }

            let command = (block["input"] as? [String: Any])?["command"] as? String ?? ""
            let creates = name == "Bash" ? command.contains("gh issue create") : name.hasPrefix("mcp__") && name.hasSuffix("create_issue")
            return creates ? block["id"] as? String : nil
        })
        guard !ids.isEmpty else { return [] }

        let results = lines.filter { line in has(line, #""type":"tool_result""#) && ids.contains { id in has(line, id) } }
        return objects(Array(results)).flatMap(blocks).flatMap { block -> [IssueRef] in
            guard block["type"] as? String == "tool_result", block["is_error"] as? Bool != true,
                  let id = block["tool_use_id"] as? String, ids.contains(id)
            else { return [] }

            let text = block["content"] as? String ?? (block["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
            return IssueRef.typed(in: text)
        }
    }
}
