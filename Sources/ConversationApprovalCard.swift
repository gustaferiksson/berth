import AppKit
import BerthCore
import BerthUI
import SwiftUI

struct ConversationApprovalCard: View {
    let approval: PendingApproval
    let harness: Harness
    let since: Date?
    let answer: (RemoteKey) -> Void
    let answerAll: ([RemoteQuestion.Step]) -> Void
    let deny: (() -> Void)?
    let declineWithMessage: (() -> Void)?
    let showTerminal: () -> Void

    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        Group {
            if harness.readApproval == nil {
                // swiftlint:disable:next glass_in_content - floating approval overlay above the composer, not transcript content
                card.glassEffect(.regular.tint(theme.needsYou.opacity(0.1)), in: .rect(cornerRadius: 26))
            } else {
                card
                    .background(theme.background ?? Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 26))
                    .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(theme.needsYou.opacity(0.22)) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(isQuestion ? "Question from \(harness.name)" : "Approval needed")
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Label(isQuestion ? "Question" : "Needs Approval", systemImage: "exclamationmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .tracking(0.5)
                    .textCase(.uppercase)
                    .foregroundStyle(theme.needsYou)
                Spacer()
                if let since {
                    ConversationElapsed(since: since)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Menu("More", systemImage: "ellipsis") {
                    if deny != nil, let declineWithMessage { Button("Deny with Message…", systemImage: "text.bubble", action: declineWithMessage) }
                    Button("Show Terminal", systemImage: "apple.terminal", action: showTerminal)
                }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var isQuestion: Bool {
        switch approval {
        case .question, .questions: true
        default: false
        }
    }

    @ViewBuilder private var dismissButton: some View {
        if let deny {
            HStack {
                Spacer()
                Button("Dismiss", action: deny)
                    .buttonStyle(.berth)
                    .controlSize(.large)
                    .keyboardShortcut(.cancelAction)
                    .help("Dismiss (⎋)")
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch approval {
        case let .permission(tool, target, detail, edit):
            Text(verbatim: tool)
                .font(.headline)
            if let detail {
                Text(verbatim: detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let edit {
                Text(verbatim: target)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                ScrollView {
                    ConversationDiff(rows: ToolDiff.rows(old: edit.old, new: edit.new), language: target, isExpanded: true)
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                ConversationCodeBlock(text: target, syntax: tool == "Bash" ? "bash" : nil, maxHeight: 160)
            }
            buttons(allow: "Allow", deny: "Deny", always: harness.approvalKeys.always)

        case let .question(question, options, takesText):
            Text(verbatim: question)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                ForEach(options.enumerated(), id: \.offset) { index, option in
                    Button {
                        answer(RemoteKey(rawValue: "digit\(index + 1)") ?? .digit1)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(verbatim: "\(index + 1)")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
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
                    .help("Choose \(option.label) (\(index + 1))")
                }
            }
            if takesText, harness.supports(.questionText) {
                ConversationOtherAnswer(question: RemoteQuestion(id: 0, header: nil, text: question, isMultiSelect: false, options: options.map { .init(label: $0.label, detail: $0.detail) }), send: answerAll)
            } else if takesText {
                Text("For a different answer, choose Show Terminal in the More menu.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            dismissButton

        case let .questions(questions):
            ConversationQuestionsForm(questions: questions, dismiss: deny, send: answerAll)
                .id(questions.map(\.text))

        case let .plan(plan):
            Text("Ready to start?")
                .font(.headline)
            ScrollView {
                ConversationMarkdown(text: plan)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 280)
            .fixedSize(horizontal: false, vertical: true)
            buttons(allow: "Approve Plan", deny: "Keep Planning")

        case .loading:
            HStack(spacing: 8) {
                ConversationSpinner()
                Text("Waiting for details")
                    .foregroundStyle(.secondary)
            }

        case .unrepresentable:
            EmptyView()
        }
    }

    private func buttons(allow: String, deny title: String, always: RemoteKey? = nil) -> some View {
        HStack(spacing: 10) {
            Spacer()
            if let deny {
                Button(title, action: deny)
                    .buttonStyle(.berth)
                    .keyboardShortcut(.cancelAction)
                    .help("\(title) (⎋)")
            }
            if let always {
                Button("Always Allow") { answer(always) }
                    .buttonStyle(.berth)
            }
            Button {
                answer(harness.approvalKeys.approve)
            } label: {
                keyLabel(allow, "↩")
            }
            .buttonStyle(.berthPrimary)
            .help("\(allow) (↩)")
        }
        .controlSize(.large)
    }

    private func keyLabel(_ title: String, _ key: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
            Text(verbatim: key)
                .opacity(0.6)
                .accessibilityHidden(true)
        }
    }
}

private struct ConversationOtherAnswer: View {
    let question: RemoteQuestion
    let send: ([RemoteQuestion.Step]) -> Void

    @State private var text = ""

    var body: some View {
        let steps = RemoteQuestion.steps(answering: [question], with: [.init(other: text)])

        HStack(spacing: 8) {
            TextField("Something else", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit { if let steps { send(steps) } }
            Button("Send") {
                if let steps { send(steps) }
            }
            .disabled(steps == nil)
        }
    }
}
