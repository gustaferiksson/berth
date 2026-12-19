import AppKit
import SwiftUI

final class SettleTask {
    static let delay = Duration.milliseconds(100)

    var task: Task<Void, Never>?
}

// When the window's sidebar or inspector stops sliding, so a SettledWidth in another hosting view waits for the column and lays out once.
@MainActor
enum ColumnMotion {
    static var settlesAt = ContinuousClock.now
}

// Lays its content out at the last settled width while a column animates, then once at the new width; following every frame re-lays out the whole subtree (a transcript reflowed each reply at 30 to 47 ms a frame). Pointer drags and live resizes follow the pointer.
struct SettledWidth<Content: View>: View {
    var anchor = UnitPoint.top
    var minimum: CGFloat = 0
    @ViewBuilder let content: Content
    @State private var settled = SettledWidthValue()
    @State private var settle = SettleTask()
    @State private var settles = 0

    var body: some View {
        let _ = settles
        SettledWidthLayout(width: settled.value, anchor: anchor, minimum: minimum) { content }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                settle.task?.cancel()
                guard width >= minimum, settled.value != width else { return }
                guard settled.value != nil else {
                    settled.value = width
                    return
                }

                let isLive = NSEvent.pressedMouseButtons & 1 != 0 || NSApp.windows.contains(where: \.inLiveResize)
                settle.task = Task {
                    if !isLive {
                        guard await (try? Task.sleep(for: SettleTask.delay)) != nil else { return }

                        while ColumnMotion.settlesAt + SettleTask.delay > .now {
                            guard await (try? Task.sleep(until: ColumnMotion.settlesAt + SettleTask.delay)) != nil else { return }
                        }
                    }
                    settled.value = width
                    settles += 1
                }
            }
    }
}

private final class SettledWidthValue {
    var value: CGFloat?
}

private struct SettledWidthLayout: Layout {
    let width: CGFloat?
    let anchor: UnitPoint
    let minimum: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: width ?? proposal.width.map { max($0, minimum) }, height: proposal.height)) ?? .zero
        return CGSize(width: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let width = width ?? max(bounds.width, minimum)
        subviews.first?.place(at: CGPoint(x: bounds.minX + (bounds.width - width) * anchor.x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: proposal.height))
    }
}
