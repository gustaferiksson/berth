import Foundation

public nonisolated enum RemoteQuestionsFeature {
    public static let name = "questions"
}

public nonisolated enum RemoteQuestionTextFeature {
    public static let name = "questionText"
    public static let maxLength = 1000
}

public nonisolated enum RemotePermissionModeFeature {
    public static let name = "permissionMode"
    public static let menuName = "permissionModeMenu"
}

public nonisolated struct RemoteQuestion: Codable, Equatable, Sendable, Identifiable {
    public struct Option: Codable, Equatable, Sendable {
        public let label: String
        public let detail: String?
        public let preview: String?

        public init(label: String, detail: String?, preview: String? = nil) {
            self.label = label
            self.detail = detail
            self.preview = preview
        }
    }

    public enum Step: Equatable, Sendable {
        case key(RemoteKey)
        case text(String)
    }

    public struct Answer: Equatable, Sendable {
        public var picked: [Int]
        public var other: String

        public init(picked: [Int] = [], other: String = "") {
            self.picked = picked
            self.other = other
        }

        public var isEmpty: Bool { picked.isEmpty && Self.clean(other).isEmpty }

        static func clean(_ text: String) -> String {
            String(text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces).prefix(RemoteQuestionTextFeature.maxLength))
        }
    }

    public let id: Int
    public let header: String?
    public let text: String
    public let isMultiSelect: Bool
    public let options: [Option]
    public let takesText: Bool

    public init(id: Int, header: String?, text: String, isMultiSelect: Bool, options: [Option], takesText: Bool = true) {
        self.id = id
        self.header = header
        self.text = text
        self.isMultiSelect = isMultiSelect
        self.options = options
        self.takesText = takesText
    }

    public static func parse(_ input: [String: Any]?) -> [Self]? {
        guard let questions = input?["questions"] as? [[String: Any]], !questions.isEmpty else { return nil }

        var parsed: [Self] = []
        for (index, question) in questions.enumerated() {
            let options = (question["options"] as? [[String: Any]] ?? []).enumerated().map { optionIndex, option in
                Option(label: option["label"] as? String ?? "Option \(optionIndex + 1)", detail: option["description"] as? String, preview: (option["preview"] as? String).flatMap { $0.isEmpty ? nil : $0 })
            }
            guard let text = question["question"] as? String, (1...9).contains(options.count) else { return nil }

            parsed.append(Self(id: index, header: question["header"] as? String, text: text, isMultiSelect: question["multiSelect"] as? Bool == true, options: options, takesText: question["takesText"] as? Bool != false))
        }
        return parsed
    }

    // Claude Code's dialog: a number key picks (single-select also advances) or toggles; the Other row is the digit after the last option (Down presses when it passes nine) and takes pasted text, which Enter confirms. Multi-select leaves its cursor on the first row, so it needs Down past the Other row onto Next or Submit, then Enter; a review tab takes one more Enter unless the only question is single-select.
    public static func steps(answering questions: [Self], with answers: [Answer]) -> [Step]? {
        guard questions.count == answers.count else { return nil }

        var steps: [Step] = []
        for (question, answer) in zip(questions, answers) {
            let picked = answer.picked
            let other = Answer.clean(answer.other)
            let digits = picked.sorted().compactMap { index in
                question.options.indices.contains(index) ? RemoteKey(rawValue: "digit\(index + 1)") : nil
            }
            guard digits.count == picked.count, Set(picked).count == picked.count else { return nil }

            let count = question.options.count
            if !question.isMultiSelect {
                guard digits.count + (other.isEmpty ? 0 : 1) == 1 else { return nil }

                if other.isEmpty {
                    steps += digits.map(Step.key)
                } else {
                    steps += RemoteKey(rawValue: "digit\(count + 1)").map { [.key($0)] } ?? Array(repeating: .key(.arrowDown), count: count)
                    steps += [.text(other), .key(.enter)]
                }
                continue
            }

            steps += digits.map(Step.key)
            if other.isEmpty {
                steps += Array(repeating: .key(.arrowDown), count: count + 1)
            } else {
                steps += Array(repeating: .key(.arrowDown), count: count) + [.text(other), .key(.enter)]
            }
            steps.append(.key(.enter))
        }
        if questions.count > 1 || questions[0].isMultiSelect { steps.append(.key(.enter)) }
        return steps
    }

    public static func keys(answering questions: [Self], with choices: [[Int]]) -> [RemoteKey]? {
        steps(answering: questions, with: choices.map { Answer(picked: $0) })?.compactMap { step in
            if case let .key(key) = step { key } else { nil }
        }
    }
}
