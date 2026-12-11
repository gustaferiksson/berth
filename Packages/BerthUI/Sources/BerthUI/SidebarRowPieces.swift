import BerthCore
import SwiftUI
import UniformTypeIdentifiers

public struct FilterCapsule<Options: View>: View {
    let text: Binding<String>
    let isFocused: FocusState<Bool>.Binding
    let onKeyPress: (KeyPress) -> KeyPress.Result
    @ViewBuilder let options: Options

    public init(text: Binding<String>, isFocused: FocusState<Bool>.Binding, onKeyPress: @escaping (KeyPress) -> KeyPress.Result, @ViewBuilder options: () -> Options) {
        self.text = text
        self.isFocused = isFocused
        self.onKeyPress = onKeyPress
        self.options = options()
    }

    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Filter", text: text)
                .textFieldStyle(.plain)
                .focused(isFocused)
                .onKeyPress(keys: [.escape, .downArrow], action: onKeyPress)
            if !text.wrappedValue.isEmpty {
                Button("Clear Filter", systemImage: "xmark.circle.fill") { text.wrappedValue = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            options
        }
        .font(.body)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .glassEffect(.regular, in: .capsule)
    }
}

public struct HeaderButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        HeaderButton(configuration: configuration)
    }

    private struct HeaderButton: View {
        let configuration: ButtonStyleConfiguration
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .font(.body.weight(.medium))
                .foregroundStyle(Color.secondary)
                .frame(width: 20, height: 20)
                .background(Color.primary.opacity(configuration.isPressed ? 0.12 : isHovering ? 0.06 : 0), in: .rect(cornerRadius: 6))
                .contentShape(.rect)
                .onHover { isHovering = $0 }
        }
    }
}

public struct RowFill: View {
    let opacity: Double
    var color = Color.primary
    var cornerRadius = 10.0
    var verticalInset = 2.0

    public init(opacity: Double, color: Color = .primary, cornerRadius: Double = 10.0, verticalInset: Double = 2.0) {
        self.opacity = opacity
        self.color = color
        self.cornerRadius = cornerRadius
        self.verticalInset = verticalInset
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(color.opacity(opacity))
            .padding(.leading, 8)
            .padding(.trailing, 8)
            .padding(.vertical, verticalInset)
    }
}

public enum RowState: Equatable {
    case working
    case compacting
    case waitingOnTasks
    case runningShell
    case needsYou(String?)

    public init?(live: LiveSession?, isWaitingOnTasks: Bool = false) {
        guard let live else { return nil }

        switch live.activity {
        case .working: self = live.isCompacting ? .compacting : isWaitingOnTasks ? .waitingOnTasks : .working
        case let .needsInput(reason): self = .needsYou(reason)
        case .shell: self = .runningShell
        case .idle: return nil
        }
    }
}

public struct StatusSlot: View {
    public static let width = 14.0

    let state: RowState?
    let isUnread: Bool
    var isOpen = false
    var isTerminal = false
    var isControlled = false
    @Environment(\.ghosttyTheme) private var theme

    public init(state: RowState?, isUnread: Bool, isOpen: Bool = false, isTerminal: Bool = false, isControlled: Bool = false) {
        self.state = state
        self.isUnread = isUnread
        self.isOpen = isOpen
        self.isTerminal = isTerminal
        self.isControlled = isControlled
    }

    public var body: some View {
        ZStack {
            if isTerminal {
                Image(systemName: "apple.terminal")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary)
                    .accessibilityHidden(true)
            } else if case let .needsYou(reason) = state {
                Circle()
                    .fill(theme.needsYou)
                    .frame(width: 6, height: 6)
                    .help("Needs you\(reason.map { " · \($0)" } ?? "")")
                    .accessibilityLabel("Needs you")
            } else if state == .working {
                if isControlled {
                    Image(systemName: "link")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Controlled by another session")
                        .help("Controlled by another session")
                } else {
                    WorkingDots(label: "Working")
                        .scaleEffect(0.875)
                }
            } else if state == .compacting {
                WorkingDots(label: "Compacting", tint: .blue)
                    .scaleEffect(0.875)
            } else if state == .waitingOnTasks {
                WaitingDot()
            } else if state == .runningShell, !isUnread {
                Circle()
                    .fill(theme.shellAttached)
                    .frame(width: 6, height: 6)
                    .help("Background shell running")
                    .accessibilityLabel("Background shell running")
            } else if isUnread {
                Circle()
                    .fill(theme.unread)
                    .frame(width: 6, height: 6)
                    .help("Unread")
                    .accessibilityLabel("Unread")
            } else if isOpen {
                Circle()
                    .strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1)
                    .frame(width: 5, height: 5)
                    .help("Open in a tab")
                    .accessibilityLabel("Open in a tab")
            }
        }
        .frame(width: Self.width, height: 16)
    }
}

public struct ContextRing: View {
    let context: SessionContext
    let window: Int
    @Environment(\.ghosttyTheme) private var theme

    public init(context: SessionContext, window: Int) {
        self.context = context
        self.window = window
    }

    public var body: some View {
        let fill = Double(context.tokens) / Double(window)
        ZStack {
            Circle()
                .strokeBorder(Color.primary.opacity(0.2), lineWidth: 2)
            Circle()
                .inset(by: 1)
                .trim(from: 0, to: fill)
                .stroke(fill >= 0.9 ? theme.closed : fill >= 0.7 ? theme.needsYou : Color.secondary, lineWidth: 2)
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 13, height: 13)
        .help("\(tokenCount(context.tokens)) of \(tokenCount(window)) context")
        .accessibilityLabel("Context \(fill.formatted(.wholePercent)) full")
    }
}

public func tokenCount(_ tokens: Int) -> String {
    if tokens < 1000 { return "\(tokens)" }
    if tokens < 1_000_000 { return "\((tokens + 500) / 1000)k" }
    return "\((Double(tokens) / 1_000_000).formatted(.number.precision(.fractionLength(0...1))))M"
}

public extension PullRequestState {
    func color(in theme: GhosttyTheme) -> Color {
        if self == .open { return theme.working }
        if self == .merged { return theme.merged }
        if self == .closed { return theme.closed }
        return Color.secondary
    }
}

public struct CompactLabel: LabelStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

public func age(since date: Date) -> String {
    let seconds = max(0, Int(Date.now.timeIntervalSince(date)))
    if seconds < 60 { return "now" }
    if seconds < 3600 { return "\(seconds / 60)m" }
    if seconds < 86_400 { return "\(seconds / 3600)h" }
    if seconds < 7 * 86_400 { return "\(seconds / 86_400)d" }
    return "\(seconds / (7 * 86_400))w"
}
