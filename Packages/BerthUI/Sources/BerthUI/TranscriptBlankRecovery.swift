#if os(macOS)
import BerthCore
#endif
import OSLog
import SwiftUI

public struct TranscriptBlankRecovery: ViewModifier {
    let logger: Logger
    let sessionID: String?
    let turnCount: Int
    let lastTurnID: String?
    let queuedCount: Int
    let pendingCount: Int
    @Binding var visibleRows: Set<String>
    @Binding var epoch: Int
    @Binding var position: ScrollPosition
    @State private var geometry = ScrollGeometry(contentOffset: .zero, contentSize: .zero, contentInsets: EdgeInsets(), containerSize: .zero)
    @State private var phase = ScrollPhase.idle
    @State private var rebuilds = 0

    public init(logger: Logger, sessionID: String?, turnCount: Int, lastTurnID: String?, queuedCount: Int, pendingCount: Int, visibleRows: Binding<Set<String>>, epoch: Binding<Int>, position: Binding<ScrollPosition>) {
        self.logger = logger
        self.sessionID = sessionID
        self.turnCount = turnCount
        self.lastTurnID = lastTurnID
        self.queuedCount = queuedCount
        self.pendingCount = pendingCount
        _visibleRows = visibleRows
        _epoch = epoch
        _position = position
    }

    private var hasNoVisibleRows: Bool { TranscriptScroll.hasNoVisibleRows(turns: turnCount, visibleRows: visibleRows.count) }
    private var isBlank: Bool { hasNoVisibleRows && phase == .idle }

    public func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, value in geometry = value }
            .onScrollPhaseChange { _, value in phase = value }
            .onChange(of: hasNoVisibleRows) {
                if !hasNoVisibleRows { rebuilds = 0 }
            }
            .onChange(of: epoch) { phase = .idle }
            .task(id: isBlank ? epoch : -1) {
                guard isBlank, rebuilds < TranscriptScroll.maxRebuilds else { return }

                try? await Task.sleep(for: TranscriptScroll.blankDelay)
                guard !Task.isCancelled, isBlank else { return }

                logger.notice("no visible transcript rows, rebuilding: offset \(Int(geometry.contentOffset.y)) content \(Int(geometry.contentSize.height)) container \(Int(geometry.containerSize.height)) bottomInset \(Int(geometry.contentInsets.bottom)) session \(sessionID ?? "-", privacy: .public) turns \(turnCount) last \(lastTurnID ?? "-", privacy: .public) queued \(queuedCount) pending \(pendingCount)")
                rebuilds += 1
                visibleRows.removeAll()
                epoch += 1
            }
            .task(id: epoch) {
                guard epoch > 0 else { return }

                position.scrollTo(edge: .bottom)
            }
    }
}

public struct TranscriptRowVisibility: ViewModifier {
    let id: String
    @Binding var visibleRows: Set<String>
    @Binding var epoch: Int

    public init(id: String, visibleRows: Binding<Set<String>>, epoch: Binding<Int>) {
        self.id = id
        _visibleRows = visibleRows
        _epoch = epoch
    }

    public func body(content: Content) -> some View {
        let rowEpoch = epoch
        content
            .onScrollVisibilityChange(threshold: 0.001) { isVisible in
                guard epoch == rowEpoch else { return }

                if isVisible { visibleRows.insert(id) } else { visibleRows.remove(id) }
            }
            .onDisappear {
                guard epoch == rowEpoch else { return }

                visibleRows.remove(id)
            }
    }
}
