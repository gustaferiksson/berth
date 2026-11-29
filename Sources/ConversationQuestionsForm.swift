import BerthCore
import SwiftUI

struct ConversationQuestionsForm: View {
    let questions: [RemoteQuestion]
    let send: ([RemoteKey]) -> Void

    @State private var choices: [[Int]]
    @State private var isSending = false

    init(questions: [RemoteQuestion], send: @escaping ([RemoteKey]) -> Void) {
        self.questions = questions
        self.send = send
        _choices = State(initialValue: questions.map { _ in [] })
    }

    var body: some View {
        let keys = choices.contains(where: \.isEmpty) ? nil : RemoteQuestion.keys(answering: questions, with: choices)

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
            HStack {
                Spacer()
                Button("Send Answers") {
                    guard let keys else { return }

                    isSending = true
                    send(keys)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(keys == nil || isSending)
            }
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
                let isPicked = choices[question.id].contains(index)
                Button {
                    toggle(index, in: question)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: symbol(isPicked: isPicked, isMultiSelect: question.isMultiSelect))
                            .foregroundStyle(isPicked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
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
                .tint(isPicked ? .accentColor : nil)
                .accessibilityAddTraits(isPicked ? .isSelected : [])
                .disabled(isSending)
            }
            Text(question.isMultiSelect ? "Choose any that apply" : "Choose one")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func symbol(isPicked: Bool, isMultiSelect: Bool) -> String {
        if isMultiSelect { return isPicked ? "checkmark.square.fill" : "square" }

        return isPicked ? "largecircle.fill.circle" : "circle"
    }

    private func toggle(_ index: Int, in question: RemoteQuestion) {
        if !question.isMultiSelect {
            choices[question.id] = [index]
        } else if let existing = choices[question.id].firstIndex(of: index) {
            choices[question.id].remove(at: existing)
        } else {
            choices[question.id].append(index)
        }
    }
}
