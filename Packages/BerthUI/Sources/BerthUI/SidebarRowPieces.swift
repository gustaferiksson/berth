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

public enum CardSegment: Equatable {
    case whole, top, middle, bottom
}

public struct CardFill: View {
    let segment: CardSegment
    let isSelected: Bool
    let isHighlighted: Bool

    public init(segment: CardSegment, isSelected: Bool, isHighlighted: Bool) {
        self.segment = segment
        self.isSelected = isSelected
        self.isHighlighted = isHighlighted
    }

    public var body: some View {
        let top = segment == .whole || segment == .top ? SidebarRowLayout.cardRadius : 0
        let bottom = segment == .whole || segment == .bottom ? SidebarRowLayout.cardRadius : 0
        let isWhole = segment == .whole
        let cardFill = isWhole && isSelected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(isWhole && isHighlighted ? 0.08 : 0.05)
        UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous)
            .fill(cardFill)
            .overlay {
                if !isWhole, isSelected || isHighlighted {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05))
                        .padding(.horizontal, 4)
                        .padding(.top, top > 0 ? 4 : 1)
                        .padding(.bottom, bottom > 0 ? 4 : 1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, top > 0 ? SidebarRowLayout.cardGap / 2 : 0)
            .padding(.bottom, bottom > 0 ? SidebarRowLayout.cardGap / 2 : 0)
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

public enum StatusMark {
    case harness(Harness)
    case symbol(String)
}

public struct StatusSlot: View {
    public static let width = 18.0

    let mark: StatusMark
    let state: RowState?
    let isUnread: Bool
    var isOpen = false
    var isControlled = false
    var handoffSource: Harness?
    @Environment(\.ghosttyTheme) private var theme

    public init(mark: StatusMark, state: RowState?, isUnread: Bool, isOpen: Bool = false, isControlled: Bool = false, handoffSource: Harness? = nil) {
        self.mark = mark
        self.state = state
        self.isUnread = isUnread
        self.isOpen = isOpen
        self.isControlled = isControlled
        self.handoffSource = handoffSource
    }

    public var body: some View {
        ZStack {
            Circle()
                .fill(.quaternary)
                .frame(width: 14, height: 14)
            Group {
                if case let .harness(harness) = mark {
                    Image(harness.asset)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 9, height: 9)
                        .accessibilityLabel(harness.name)
                } else if case let .symbol(name) = mark {
                    Image(systemName: name)
                        .font(.system(size: 8, weight: .medium))
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(isOpen || state != nil ? Color.primary : Color.secondary)
            ring
        }
        .frame(width: Self.width, height: Self.width)
        .overlay(alignment: .topTrailing) {
            if isUnread {
                Circle()
                    .fill(theme.unread)
                    .frame(width: 7, height: 7)
                    .offset(x: 2, y: -2)
                    .help("Unread")
                    .accessibilityLabel("Unread")
            }
        }
        .overlay(alignment: .bottomLeading) {
            if let handoffSource {
                HarnessBadge(harness: handoffSource, size: 10)
                    .offset(x: -3, y: 3)
                    .help("Continued from \(handoffSource.name)")
                    .accessibilityLabel("Continued from \(handoffSource.name)")
            }
        }
        .frame(height: 16)
    }

    @ViewBuilder private var ring: some View {
        if case let .needsYou(reason) = state {
            Circle()
                .strokeBorder(theme.needsYou, lineWidth: 1.5)
                .help("Needs you\(reason.map { " · \($0)" } ?? "")")
                .accessibilityLabel("Needs you")
        } else if state == .working, isControlled {
            Circle()
                .strokeBorder(theme.working, lineWidth: 1.5)
                .help("Controlled by another session")
                .accessibilityLabel("Controlled by another session")
        } else if state == .working || state == .compacting {
            let color = state == .working ? theme.working : Color.blue
            Spinning(period: 1.2, isAnimating: true) {
                Circle()
                    .inset(by: 0.75)
                    .trim(from: 0, to: 0.75)
                    .stroke(AngularGradient(stops: [.init(color: color.opacity(0), location: 0), .init(color: color, location: 0.75)], center: .center), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }
            .help(state == .working ? "Working" : "Compacting")
            .accessibilityLabel(state == .working ? "Working" : "Compacting")
        } else if state == .waitingOnTasks {
            Circle()
                .strokeBorder(theme.working.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [2, 2]))
                .help("Waiting on background tasks")
                .accessibilityLabel("Waiting on background tasks")
        } else if state == .runningShell {
            Circle()
                .strokeBorder(theme.shellAttached, lineWidth: 1.5)
                .help("Background shell running")
                .accessibilityLabel("Background shell running")
        }
    }
}

public struct HarnessBadge: View {
    let harness: Harness
    let size: Double
    var ring: Color?

    public init(harness: Harness, size: Double, ring: Color? = nil) {
        self.harness = harness
        self.size = size
        self.ring = ring
    }

    public var body: some View {
        Image(harness.asset)
            .resizable()
            .scaledToFit()
            .foregroundStyle(Color.primary)
            .frame(width: size * 0.6, height: size * 0.6)
            .frame(width: size, height: size)
            .background(.background, in: .circle)
            .accessibilityLabel(harness.name)
            .overlay { Circle().strokeBorder(ring ?? Color.secondary.opacity(0.5), lineWidth: ring == nil ? 0.75 : 1.25) }
    }
}

public struct DelegateMark {
    let harness: Harness
    let isWaiting: Bool

    public init(harness: Harness, isWaiting: Bool) {
        self.harness = harness
        self.isWaiting = isWaiting
    }
}

public struct DelegateCapsule: View {
    let marks: [DelegateMark]
    let waitingCount: Int
    @Environment(\.ghosttyTheme) private var theme

    public init(marks: [DelegateMark], waitingCount: Int) {
        self.marks = marks
        self.waitingCount = waitingCount
    }

    public var body: some View {
        let isWaiting = waitingCount > 0
        let count = marks.isEmpty ? waitingCount : marks.count
        let label: LocalizedStringKey = isWaiting ? "^[\(waitingCount) delegate](inflect: true) waiting for you" : "^[\(count) delegate](inflect: true)"
        HStack(spacing: 3) {
            HStack(spacing: -4) {
                ForEach(marks.indices.prefix(3), id: \.self) { index in
                    HarnessBadge(harness: marks[index].harness, size: 14, ring: marks[index].isWaiting ? theme.needsYou : nil)
                }
            }
            Text(count, format: .number)
                .font(.caption2.monospacedDigit())
        }
        .foregroundStyle(isWaiting ? theme.needsYou : Color.secondary)
        .padding(.leading, marks.isEmpty ? 5 : 1)
        .padding(.trailing, 5)
        .padding(.vertical, 1)
        .background((isWaiting ? theme.needsYou : Color.primary).opacity(isWaiting ? 0.18 : 0.08), in: .capsule)
        .fixedSize()
        .help(label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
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
