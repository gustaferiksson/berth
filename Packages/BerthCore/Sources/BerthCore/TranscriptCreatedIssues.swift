import Foundation

extension Transcript {
    static func createdIssues(in data: Data, dropFirst: Bool) -> [IssueRef] {
        let lines = data.split(separator: UInt8(ascii: "\n")).dropFirst(dropFirst ? 1 : 0)
        let has = { (line: Data, text: String) in line.range(of: Data(text.utf8)) != nil }
        let objects = { (lines: [Data]) in lines.compactMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } }
        let blocks = { (object: [String: Any]) in (object["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? [] }

        let creators = lines.filter { has($0, #""type":"tool_use""#) && (has($0, "gh issue create") || has($0, "create_issue")) }
        let ownLine = Dictionary(objects(Array(creators)).flatMap(blocks).compactMap { block -> (String, Bool)? in
            guard block["type"] as? String == "tool_use", let name = block["name"] as? String else { return nil }

            let input = block["input"] as? [String: Any] ?? [:]
            let script = name == "Bash" ? input["command"] as? String : name == "REPL" ? input["code"] as? String : nil
            let isMCP = name.hasPrefix("mcp__") && name.hasSuffix("create_issue")
            guard let id = block["id"] as? String, isMCP || script?.contains("gh issue create") == true else { return nil }

            return (id, !isMCP)
        }) { first, _ in first }
        let ids = Set(ownLine.keys)
        guard !ids.isEmpty else { return [] }

        let results = lines.filter { line in has(line, #""type":"tool_result""#) && ids.contains { id in has(line, id) } }
        return objects(Array(results)).flatMap(blocks).flatMap { block -> [IssueRef] in
            guard block["type"] as? String == "tool_result", block["is_error"] as? Bool != true,
                  let id = block["tool_use_id"] as? String, ids.contains(id)
            else { return [] }

            let text = block["content"] as? String ?? (block["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
            guard ownLine[id] == true else { return IssueRef.typed(in: text) }

            return text.split(whereSeparator: \.isNewline).flatMap { line in
                let url = line.trimmingCharacters(in: .whitespaces)
                return url.hasPrefix("https://") && !url.contains(" ") ? IssueRef.typed(in: url) : []
            }
        }
    }
}
