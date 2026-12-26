import SwiftUI

struct QuestionSheet: View {
    let session: RemoteSession
    let questions: [RemoteQuestion]

    @Environment(RemoteClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var step: Int
    @State private var answers: [RemoteQuestion.Answer]
    @State private var isSending = false

    init(session: RemoteSession, questions: [RemoteQuestion]) {
        self.session = session
        self.questions = questions
        #if DEBUG
        let preview = UserDefaults.standard.object(forKey: "snapshotQuestionStep") == nil ? nil : UserDefaults.standard.integer(forKey: "snapshotQuestionStep")
        _step = State(initialValue: preview ?? 0)
        _answers = State(initialValue: questions.map { question in .init(picked: preview == nil ? [] : question.isMultiSelect ? [0, 2].filter { $0 < question.options.count } : [0]) })
        #else
        _step = State(initialValue: 0)
        _answers = State(initialValue: questions.map { _ in RemoteQuestion.Answer() })
        #endif
    }

    var body: some View {
        let isReview = step == questions.count

        NavigationStack {
            Group {
                if isReview {
                    review
                } else {
                    page(questions[step])
                }
            }
            .navigationTitle(isReview ? "Review" : "Question \(step + 1) of \(questions.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .disabled(isSending)
                }
            }
            .safeAreaInset(edge: .bottom) {
                footer(isReview: isReview)
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(isSending)
    }

    private func page(_ question: RemoteQuestion) -> some View {
        List {
            Section {
                if let header = question.header {
                    Text(header)
                        .font(.caption.weight(.semibold))
                        .textCase(.uppercase)
                        .foregroundStyle(.secondary)
                }
                QuestionText(text: question.text, font: .title3.weight(.semibold))
            }
            .listRowBackground(Color.clear)
            .listRowInsets(.init(top: 4, leading: 4, bottom: 4, trailing: 4))
            Section {
                ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                    let isPicked = answers[question.id].picked.contains(index)
                    Button {
                        toggle(index, in: question)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: symbol(isPicked: isPicked, isMultiSelect: question.isMultiSelect))
                                .font(.title3)
                                .foregroundStyle(isPicked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.label)
                                    .foregroundStyle(.primary)
                                if let detail = option.detail {
                                    Text(detail)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isPicked ? .isSelected : [])
                }
            } footer: {
                Text(question.isMultiSelect ? "Choose any that apply" : "Choose one")
            }
            if let preview = answers[question.id].picked.last.flatMap({ question.options[$0].preview }) {
                Section {
                    Text(verbatim: preview)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                }
            }
            Section {
                if canType {
                    TextField("Something else", text: otherText(for: question), axis: .vertical)
                        .lineLimit(1...5)
                }
            } footer: {
                Text(typingNote)
                    .onAppear { if !canType { client.reportBlocked(typingNote) } }
            }
        }
        .sensoryFeedback(.selection, trigger: answers)
    }

    private var canType: Bool {
        client.features.contains(RemoteQuestionTextFeature.name) && session.agent?.canAnswerWithText == true
    }

    private var typingNote: String {
        if canType { return "Or type your own answer" }

        return client.features.contains(RemoteQuestionTextFeature.name) ? "To type your own answer, use \(session.agent?.name ?? "the agent") on your Mac" : "To type your own answer, update Berth on your Mac"
    }

    private func otherText(for question: RemoteQuestion) -> Binding<String> {
        Binding {
            answers[question.id].other
        } set: { text in
            answers[question.id].other = text
            if !question.isMultiSelect, !text.isEmpty { answers[question.id].picked = [] }
        }
    }

    private var review: some View {
        List {
            ForEach(questions) { question in
                Section(question.header ?? question.text) {
                    // swiftlint:disable:next foreach_inline_transform - a List needs a fixed row count per element, and picked holds a few option indexes
                    ForEach(answers[question.id].picked.sorted(), id: \.self) { index in
                        Label(question.options[index].label, systemImage: "checkmark")
                    }
                    if canType, !answers[question.id].other.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Label(answers[question.id].other, systemImage: "character.cursor.ibeam")
                    }
                }
            }
        }
    }

    private func footer(isReview: Bool) -> some View {
        let canContinue = isReview || !answers[step].isEmpty

        return HStack(spacing: 12) {
            if step > 0 {
                Button("Back") { step -= 1 }
                    .buttonStyle(.bordered)
                    .disabled(isSending)
            }
            Button {
                if isReview {
                    send()
                } else {
                    step += 1
                }
            } label: {
                if isSending {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else {
                    Text(isReview ? "Send Answers" : step == questions.count - 1 ? "Review" : "Next")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.neutralProminent)
            .disabled(!canContinue || isSending || client.state != .connected)
        }
        .controlSize(.large)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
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

    private func send() {
        guard let steps = RemoteQuestion.steps(answering: questions, with: answers) else { return }

        isSending = true
        Task {
            await client.answer(steps, in: session)
            dismiss()
        }
    }
}

struct QuestionText: View {
    let text: String
    let font: Font

    var body: some View {
        let lines = text.components(separatedBy: "\n")
        let isDrawn = { (line: String) in line.contains(/[\u{2500}-\u{257F}]|^\s*(\+-{2}|\|.*\|)/) }

        if let first = lines.firstIndex(where: isDrawn), let last = lines.lastIndex(where: isDrawn), first < last {
            let before = lines[..<first].joined(separator: "\n").trimmingCharacters(in: .newlines)
            let after = lines[(last + 1)...].joined(separator: "\n").trimmingCharacters(in: .newlines)

            VStack(alignment: .leading, spacing: 12) {
                if !before.isEmpty { Text(before).font(font) }
                ScrollView(.horizontal) {
                    Text(verbatim: lines[first...last].joined(separator: "\n"))
                        .font(.footnote.monospaced())
                        .fixedSize()
                        .padding(12)
                }
                .background(.quaternary, in: .rect(cornerRadius: 12))
                if !after.isEmpty { Text(after).font(font) }
            }
        } else {
            Text(text)
                .font(font)
        }
    }
}

struct NeutralProminentButtonStyle: PrimitiveButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .foregroundStyle(isEnabled ? Color(.systemBackground) : Color.secondary)
            .buttonStyle(.borderedProminent)
            .tint(.primary)
    }
}

extension PrimitiveButtonStyle where Self == NeutralProminentButtonStyle {
    static var neutralProminent: Self { Self() }
}
