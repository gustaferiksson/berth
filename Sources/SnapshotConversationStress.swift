#if DEBUG
import BerthCore
import Foundation

extension Snapshot {
    static var showsStressConversation: Bool { UserDefaults.standard.bool(forKey: "snapshotConversationStress") }

    private static let stressLanguages = ["swift", "python", "typescript", "rust", "go", "json"]

    static func stressConversationFixture(turns: Int) throws -> Data {
        let finished = Date.now.addingTimeInterval(-30)
        var data = Data()
        for turn in 1...turns {
            let id = "stress-\(turn)"
            let start = finished.addingTimeInterval(-Double(turns - turn + 1) * 60)
            let prompt = turn.isMultiple(of: 5)
                ? "Batch \(turn) 🚀 check the ledger export again. 台帳の合計を確認して、差分があれば表にしてください。"
                : "Check the invented ledger export for batch \(turn), fix the rounding and show the code."
            try data.append(conversationRecord(id: "\(id)-prompt", type: "user", date: start, blocks: [["type": "text", "text": prompt]]))
            try data.append(conversationRecord(id: "\(id)-intro", type: "assistant", date: start.addingTimeInterval(1), blocks: [["type": "text", "text": stressIntro(turn: turn)]]))
            var calls = (0..<(4 + turn % 6)).map { stressTool(turn: turn, index: $0) }
            if turn.isMultiple(of: 10) { calls.append(stressQuestion(turn: turn)) }
            if turn.isMultiple(of: 7) { calls.append(("Task", ["description": "Audit batch \(turn) totals", "prompt": "Recount the totals of batch \(turn) against the ledger.", "subagent_type": "general-purpose"], "Batch \(turn) totals match the ledger. Two rows have no currency code and were skipped on purpose.")) }
            if turn.isMultiple(of: 9) { calls.append(stressDelegate(turn: turn)) }
            for (index, call) in calls.enumerated() {
                let callID = "\(id)-tool-\(index)"
                let date = start.addingTimeInterval(Double(2 * index + 2))
                try data.append(conversationRecord(id: callID, type: "assistant", date: date, blocks: [["type": "tool_use", "id": callID, "name": call.name, "input": call.input]]))
                try data.append(conversationRecord(id: "\(callID)-result", type: "user", date: date.addingTimeInterval(1), blocks: [["type": "tool_result", "tool_use_id": callID, "content": call.output]]))
            }
            try data.append(conversationRecord(id: "\(id)-reply", type: "assistant", date: start.addingTimeInterval(50), blocks: [["type": "text", "text": stressReply(turn: turn)]]))
        }
        return data
    }

    private static func stressIntro(turn: Int) -> String {
        "I'll read the **batch \(turn)** sources first, then fix `roundedTotal(for:)` and rerun the [export tests](https://example.com/ledger/tests/\(turn))."
    }

    private static func stressTool(turn: Int, index: Int) -> (name: String, input: [String: Any], output: String) {
        let file = "\(conversationFolder)/Sources/Batch\(turn)/Ledger\(index).swift"
        switch index % 5 {
        case 0:
            return ("Read", ["file_path": file], (1...30).map { "\($0)\tlet row\($0) = ledger.rows[\($0 - 1)].amount.rounded(.toNearestOrEven)" }.joined(separator: "\n"))

        case 1:
            let old = (1...6).map { "    let total\($0) = rows[\($0)].amount * rate" }.joined(separator: "\n")
            let new = (1...8).map { "    let total\($0) = (rows[\($0)].amount * rate).rounded(scale: 2)" }.joined(separator: "\n")
            return ("Edit", ["file_path": file, "old_string": old, "new_string": new], "The file \(file) has been updated.")

        case 2:
            let output = (1...15).map { "Test Case 'LedgerBatch\(turn)Tests.testRow\($0)' passed (0.0\($0 % 10) seconds)" }.joined(separator: "\n")
            return ("Bash", ["command": "swift test --filter LedgerBatch\(turn)Tests", "description": "Run the batch tests"], output + "\nExecuted 15 tests, with 0 failures.")

        case 3:
            return ("Grep", ["pattern": "roundedTotal", "path": "Sources/Batch\(turn)"], (1...8).map { "\(file):\($0 * 7):    let value = roundedTotal(for: rows[\($0)])" }.joined(separator: "\n"))

        default:
            return ("Glob", ["pattern": "Sources/Batch\(turn)/**/*.swift"], (0..<6).map { "\(conversationFolder)/Sources/Batch\(turn)/Ledger\($0).swift" }.joined(separator: "\n"))
        }
    }

    private static func stressQuestion(turn: Int) -> (name: String, input: [String: Any], output: String) {
        let question = "Which rounding should batch \(turn) use?"
        let options: [[String: Any]] = [["label": "Banker's rounding", "description": "Matches the ledger"], ["label": "Half up", "description": "Matches the old export"]]
        return ("AskUserQuestion", ["questions": [["question": question, "header": "Rounding", "multiSelect": false, "options": options]]], "User has answered your questions: \"\(question)\"=\"Banker's rounding\". You can now continue with the user's answers in mind.")
    }

    private static func stressDelegate(turn: Int) -> (name: String, input: [String: Any], output: String) {
        let title = "Recount batch \(turn) in Codex"
        let delegate = ControlDelegate(delegateId: String(format: "%08x", turn * 2_654_435), status: .idle, harness: "codex", title: title, summary: "Batch \(turn) recounted: 412 rows, totals match to the cent.")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let result = String(decoding: (try? encoder.encode(delegate)) ?? Data(), as: UTF8.self)
        return ("mcp__berth__delegate_task", ["harness": "codex", "model": "gpt-6-luna", "title": title, "prompt": "Recount the totals of batch \(turn) against the ledger."], result)
    }

    static func stressReply(turn: Int) -> String {
        let language = stressLanguages[turn % stressLanguages.count]
        let second = turn.isMultiple(of: 3) ? "\n\n```\(stressLanguages[(turn + 2) % stressLanguages.count])\n\(stressCode(language: stressLanguages[(turn + 2) % stressLanguages.count], turn: turn, lines: 20))\n```" : ""
        return """
        ## Batch \(turn) export ✅

        I checked the **daily ledger export** for batch \(turn) against the [settlement file](https://example.com/ledger/batches/\(turn)). The formatter now rounds once in `roundedTotal(for:)`, after the rows are summed, so a reader sees the same cents as the bank. Tied dates keep their input order, and an empty batch still writes the header row.

        The parser reads amounts as `Decimal` before sorting by date. **Currency codes stay on every row**, which lets a reader tell a missing value from a zero amount. See the [rounding notes](https://example.com/ledger/rounding) for why banker's rounding matches the ledger, and `LedgerBatch\(turn)Tests` for the cases.

        Status: ✅ totals match, ⚠️ \(turn % 4) rows skipped, 🧾 \(400 + turn) receipts, 📦 export ready 🎉

        台帳のエクスポートは日付順に並べ替えられ、合計は通貨ごとに計算されます。导出文件按日期排序，每种货币单独汇总。내보내기 파일은 날짜순으로 정렬되고 통화별로 합산됩니다.

        | Check | Input | Result | Note |
        | --- | --- | --- | --- |
        | Ordering | Dates with ties | ✅ Stable | `sort(by:)` keeps input order |
        | Empty batch | Zero rows | Header only | 空のバッチ |
        | Precision | `Decimal` amounts | Exact | Rounds once |
        | Currency | Mixed codes | Kept per row | 🇸🇪 SEK, 🇪🇺 EUR |
        | Totals | \(400 + turn) rows | Match | Within 0.00 |

        ```\(language)
        \(stressCode(language: language, turn: turn, lines: 50))
        ```\(second)

        Record the batch number with the export so a later check can find the exact input. **Next**, I'll run the full suite with `swift test` and compare the totals with [yesterday's run](https://example.com/ledger/runs/\(turn - 1)).
        """
    }

    private static func stressCode(language: String, turn: Int, lines: Int) -> String {
        let body = (1...(lines - 2)).map { line -> String in
            switch language {
            case "swift": "    let total\(line): Decimal = rows[\(line)].amount * rate // batch \(turn)"
            case "python": "    totals.append(round(rows[\(line)][\"amount\"] * rate, 2))  # batch \(turn)"
            case "typescript": "  const total\(line): number = rows[\(line)].amount * rate; // batch \(turn)"
            case "rust": "    let total_\(line): Decimal = rows[\(line)].amount * rate; // batch \(turn)"
            case "go": "\ttotal\(line) := rows[\(line)].Amount * rate // batch \(turn)"
            default: "  \"row_\(line)\": { \"amount\": \(turn * 100 + line).25, \"currency\": \"SEK\" },"
            }
        }
        let (open, close) = switch language {
        case "swift": ("func exportBatch\(turn)(rows: [Row], rate: Decimal) {", "}")
        case "python": ("def export_batch_\(turn)(rows, rate):", "    return totals")
        case "typescript": ("export function exportBatch\(turn)(rows: Row[], rate: number) {", "}")
        case "rust": ("fn export_batch_\(turn)(rows: &[Row], rate: Decimal) {", "}")
        case "go": ("func exportBatch\(turn)(rows []Row, rate float64) {", "}")
        default: ("{", "  \"batch\": \(turn)\n}")
        }
        return ([open] + body + [close]).joined(separator: "\n")
    }
}
#endif
