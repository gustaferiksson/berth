import BerthCore
import SwiftUI

public struct ConversationQuestionsForm: View {
    let questions: [RemoteQuestion]
    let dismiss: (() -> Void)?
    let send: ([RemoteQuestion.Step]) -> Void

    @State private var answers: [RemoteQuestion.Answer]
    @State private var isSending = false

    public init(questions: [RemoteQuestion], dismiss: (() -> Void)? = nil, send: @escaping ([RemoteQuestion.Step]) -> Void) {
        self.questions = questions
        self.dismiss = dismiss
        self.send = send
        #if DEBUG
        let defaults = UserDefaults.standard
        _answers = State(initialValue: questions.map { _ in .init(picked: defaults.bool(forKey: "snapshotQuestionPicked") ? [0] : [], other: defaults.string(forKey: "snapshotQuestionOther") ?? "") })
        #else
        _answers = State(initialValue: questions.map { _ in RemoteQuestion.Answer() })
        #endif
    }

    public var body: some View {
        let steps = answers.contains(where: \.isEmpty) ? nil : RemoteQuestion.steps(answering: questions, with: answers)

        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(questions) { question in
                        page(question)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 420)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Spacer()
                if let dismiss {
                    Button("Dismiss", action: dismiss)
                        .buttonStyle(.berth)
                        .keyboardShortcut(.cancelAction)
                        .help("Dismiss (⎋)")
                }
                Button("Send Answers") {
                    guard let steps else { return }

                    isSending = true
                    send(steps)
                }
                .buttonStyle(.berthPrimary)
                .keyboardShortcut(.defaultAction)
                .disabled(steps == nil || isSending)
            }
            .controlSize(.large)
        }
    }

    private func page(_ question: RemoteQuestion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let header = question.header {
                Text(verbatim: header)
                    .font(.caption.weight(.semibold))
                    .tracking(0.5)
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
            }
            Text(verbatim: question.text)
                .font(.headline)
            ForEach(question.options.enumerated(), id: \.offset) { index, option in
                let isPicked = answers[question.id].picked.contains(index)
                Button {
                    toggle(index, in: question)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: symbol(isPicked: isPicked, isMultiSelect: question.isMultiSelect))
                            .foregroundStyle(isPicked ? Color.primary : Color.secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: option.label)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.primary)
                            if let detail = option.detail {
                                Text(verbatim: detail)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 2)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.roundedRectangle(radius: 10))
                .tint(isPicked ? .primary : nil)
                .accessibilityAddTraits(isPicked ? .isSelected : [])
                .disabled(isSending)
            }
            if let preview = answers[question.id].picked.last.flatMap({ question.options[$0].preview }) {
                Text(verbatim: preview)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(.quaternary, in: .rect(cornerRadius: 10))
            }
            TextField("Something else", text: otherText(for: question), axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
                .disabled(isSending)
            Text(question.isMultiSelect ? "Choose any that apply, or type your own" : "Choose one, or type your own")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func otherText(for question: RemoteQuestion) -> Binding<String> {
        Binding {
            answers[question.id].other
        } set: { text in
            answers[question.id].other = text
            if !question.isMultiSelect, !text.isEmpty { answers[question.id].picked = [] }
        }
    }

    private func symbol(isPicked: Bool, isMultiSelect: Bool) -> String {
        if isMultiSelect { return isPicked ? "checkmark.square.fill" : "square" }

        return isPicked ? "largecircle.fill.circle" : "circle"
    }

    private func toggle(_ index: Int, in question: RemoteQuestion) {
        if !question.isMultiSelect {
            answers[question.id] = .init(picked: [index])
        } else if let existing = answers[question.id].picked.firstIndex(of: index) {
            answers[question.id].picked.remove(at: existing)
        } else {
            answers[question.id].picked.append(index)
        }
    }
}
