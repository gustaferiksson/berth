@testable import BerthCore
import Foundation
import Testing

struct RemoteQuestionsTests {
    private let transcript = [
        #"{"type":"user","uuid":"u1","message":{"role":"user","content":"Plan the export"}}"#,
        #"{"type":"assistant","uuid":"a1","message":{"content":[{"type":"tool_use","id":"q1","name":"AskUserQuestion","input":{"questions":[{"header":"Format","question":"Which format should the export use?","multiSelect":false,"options":[{"label":"CSV","description":"Opens in any spreadsheet"},{"label":"JSON","description":"Keeps nested fields"}]},{"header":"Fields","question":"Which fields should it include?","multiSelect":true,"options":[{"label":"Name"},{"label":"Email"},{"label":"Plan"}]}]}}]}}"#,
    ]

    private func questions() throws -> [RemoteQuestion] {
        let entries = TranscriptTail.entries(in: Data((transcript.joined(separator: "\n") + "\n").utf8), dropFirst: false, queue: []).entries
        let input = try JSONSerialization.jsonObject(with: Data(#require(entries.last { $0.name == "AskUserQuestion" }).text.utf8)) as? [String: Any]
        return try #require(RemoteQuestion.parse(input))
    }

    @Test func transcriptWithTwoQuestionsParsesBoth() throws {
        let parsed = try questions()

        #expect(parsed.map(\.header) == ["Format", "Fields"])
        #expect(parsed.map(\.isMultiSelect) == [false, true])
        #expect(parsed[0].options == [.init(label: "CSV", detail: "Opens in any spreadsheet"), .init(label: "JSON", detail: "Keeps nested fields")])
        #expect(parsed[1].options.map(\.label) == ["Name", "Email", "Plan"])
    }

    @Test func replaysTheDialogKeysForASingleAndAMultiSelectQuestion() throws {
        let keys = try RemoteQuestion.keys(answering: questions(), with: [[1], [0, 2]])

        #expect(keys == [.digit2, .digit1, .digit3, .arrowDown, .arrowDown, .arrowDown, .arrowDown, .enter, .enter])
    }

    @Test func aLoneSingleSelectQuestionSubmitsOnItsDigit() {
        let question = RemoteQuestion(id: 0, header: nil, text: "Which?", isMultiSelect: false, options: [.init(label: "A", detail: nil), .init(label: "B", detail: nil)])

        #expect(RemoteQuestion.keys(answering: [question], with: [[1]]) == [.digit2])
    }

    @Test func aLoneMultiSelectQuestionStillGetsAReviewEnter() {
        let question = RemoteQuestion(id: 0, header: nil, text: "Which?", isMultiSelect: true, options: [.init(label: "A", detail: nil), .init(label: "B", detail: nil)])

        #expect(RemoteQuestion.keys(answering: [question], with: [[1]]) == [.digit2, .arrowDown, .arrowDown, .arrowDown, .enter, .enter])
    }

    @Test func refusesAnswersThatDoNotFitTheQuestions() throws {
        let parsed = try questions()

        #expect(RemoteQuestion.keys(answering: parsed, with: [[0]]) == nil)
        #expect(RemoteQuestion.keys(answering: parsed, with: [[0, 1], [0]]) == nil)
        #expect(RemoteQuestion.keys(answering: parsed, with: [[2], [0]]) == nil)
    }

    @Test func questionsWithoutDigitKeysAreNotRepresentable() {
        let tenOptions = (1...10).map { #"{"label":"O\#($0)"}"# }.joined(separator: ",")

        #expect(RemoteQuestion.parse(["questions": [["question": "Which?", "options": []]]]) == nil)
        #expect(RemoteQuestion.parse(try? JSONSerialization.jsonObject(with: Data(#"{"questions":[{"question":"Which?","options":[\#(tenOptions)]}]}"#.utf8)) as? [String: Any]) == nil)
        #expect(RemoteQuestion.parse(nil) == nil)
    }

    @Test func permissionModeTravelsInTheActivityAndOlderPayloadsDecode() throws {
        let activity = RemoteActivity(tasks: [], context: nil, permissionMode: "plan")
        let decoded = try JSONDecoder().decode(RemoteActivity.self, from: JSONEncoder().encode(activity))
        let older = try JSONDecoder().decode(RemoteActivity.self, from: Data(#"{"tasks":[]}"#.utf8))

        #expect(decoded.permissionMode == "plan")
        #expect(older.permissionMode == nil)
    }

    @Test func downKeyRoundTrips() throws {
        let request = RemoteClientMessage.key(sessionID: "s", key: .arrowDown, waitingFor: "permission prompt", waitingSince: 5)
        guard case let .key(_, key, waitingFor, since) = try JSONDecoder().decode(RemoteClientMessage.self, from: JSONEncoder().encode(request)) else { throw CancellationError() }

        #expect(key == .arrowDown)
        #expect(waitingFor == "permission prompt")
        #expect(since == 5)
    }

    private func question(_ options: Int, multi: Bool = false) -> RemoteQuestion {
        RemoteQuestion(id: 0, header: nil, text: "Which?", isMultiSelect: multi, options: (1...options).map { .init(label: "O\($0)", detail: nil) })
    }

    @Test func optionPreviewsAreParsedAndEmptyOnesDropped() {
        let input = ["questions": [["question": "Which?", "options": [["label": "A", "preview": "a = 1"], ["label": "B", "preview": ""], ["label": "C"]]]]]

        #expect(RemoteQuestion.parse(input)?.first?.options.map(\.preview) == ["a = 1", nil, nil])
    }

    @Test func aSingleSelectOtherAnswerPicksTheOtherRowPastesAndConfirms() {
        let steps = RemoteQuestion.steps(answering: [question(3)], with: [.init(other: "  my own\nanswer ")])

        #expect(steps == [.key(.digit4), .text("my own answer"), .key(.enter)])
    }

    @Test func theOtherRowPastNineOptionsIsReachedWithDownPresses() {
        let steps = RemoteQuestion.steps(answering: [question(9)], with: [.init(other: "x")])

        #expect(steps == Array(repeating: RemoteQuestion.Step.key(.arrowDown), count: 9) + [.text("x"), .key(.enter)])
    }

    @Test func aMultiSelectOtherAnswerKeepsItsTogglesAndLandsOnNext() {
        let steps = RemoteQuestion.steps(answering: [question(3, multi: true)], with: [.init(picked: [0, 2], other: "more")])

        #expect(steps == [.key(.digit1), .key(.digit3), .key(.arrowDown), .key(.arrowDown), .key(.arrowDown), .text("more"), .key(.enter), .key(.enter), .key(.enter)])
    }

    @Test func otherAnswersFollowedByMoreQuestionsEndWithTheReviewEnter() {
        let steps = RemoteQuestion.steps(answering: [question(2), question(2)], with: [.init(other: "free"), .init(picked: [1])])

        #expect(steps == [.key(.digit3), .text("free"), .key(.enter), .key(.digit2), .key(.enter)])
    }

    @Test func otherTextNeedsExactlyOneAnswerOnSingleSelectAndIsCapped() {
        #expect(RemoteQuestion.steps(answering: [question(2)], with: [.init(picked: [0], other: "both")]) == nil)
        #expect(RemoteQuestion.Answer(other: " \n ").isEmpty)

        let long = String(repeating: "a", count: 5000)
        guard case let .text(text)? = RemoteQuestion.steps(answering: [question(2)], with: [.init(other: long)])?[1] else {
            Issue.record("no text step")
            return
        }

        #expect(text.count == RemoteQuestionTextFeature.maxLength)
    }

    @Test func theDigitOnlyKeysAreUnchangedForOlderCallers() throws {
        #expect(try RemoteQuestion.keys(answering: questions(), with: [[1], [0, 2]]) == [.digit2, .digit1, .digit3, .arrowDown, .arrowDown, .arrowDown, .arrowDown, .enter, .enter])
    }

    @Test func newMessagesRoundTripAndGateOnTheirFeatures() throws {
        let text = RemoteClientMessage.answerText(sessionID: "s", text: "free", waitingFor: "permission prompt", waitingSince: 3)
        let files = RemoteClientMessage.files(sessionID: "s", query: "mai")
        let reply = RemoteServerMessage.files(sessionID: "s", query: "mai", paths: ["Sources/main.swift"])

        guard case let .answerText(_, decodedText, waitingFor, since) = try JSONDecoder().decode(RemoteClientMessage.self, from: JSONEncoder().encode(text)),
              case let .files(_, query) = try JSONDecoder().decode(RemoteClientMessage.self, from: JSONEncoder().encode(files)),
              case let .files(_, _, paths) = try JSONDecoder().decode(RemoteServerMessage.self, from: JSONEncoder().encode(reply))
        else {
            Issue.record("did not round trip")
            return
        }

        #expect([decodedText, waitingFor, query, paths.first] == ["free", "permission prompt", "mai", "Sources/main.swift"])
        #expect(since == 3)
        #expect(RemoteQuestionTextFeature.name == "questionText")
        #expect(RemoteFileMentionsFeature.name == "fileMentions")
    }
}
