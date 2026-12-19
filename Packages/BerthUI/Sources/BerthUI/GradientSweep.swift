import AppKit
import SwiftUI

public struct GradientSweep<Content: View>: NSViewRepresentable {
    let period: TimeInterval
    let isAnimating: Bool
    let content: Content

    public init(period: TimeInterval, isAnimating: Bool, @ViewBuilder content: () -> Content) {
        self.period = period
        self.isAnimating = isAnimating
        self.content = content()
    }

    public func makeNSView(context _: Context) -> GradientSweepView<Content> {
        GradientSweepView(content: content)
    }

    public func updateNSView(_ view: GradientSweepView<Content>, context: Context) {
        view.update(content: content, period: period, isAnimating: isAnimating && !context.environment.accessibilityReduceMotion)
    }
}

public final class GradientSweepView<Content: View>: NSView {
    private let host: NSHostingView<Content>
    private let sweep = CAGradientLayer()
    private var period: TimeInterval = 2
    private var isAnimating = false

    init(content: Content) {
        host = NSHostingView(rootView: content)
        super.init(frame: .zero)
        wantsLayer = true
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        addSubview(host)
        sweep.colors = [NSColor.clear.cgColor, NSColor.white.cgColor, NSColor.clear.cgColor]
        sweep.startPoint = CGPoint(x: -0.6, y: 0.5)
        sweep.endPoint = CGPoint(x: 0, y: 0.5)
        layer?.mask = sweep
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(content: Content, period: TimeInterval, isAnimating: Bool) {
        host.rootView = content
        if period != self.period {
            self.period = period
            sweep.removeAnimation(forKey: "sweep")
        }
        self.isAnimating = isAnimating
        animate()
    }

    override public func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sweep.frame = bounds
        CATransaction.commit()
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        animate()
    }

    override public func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    private func animate() {
        guard isAnimating, window != nil else {
            sweep.removeAnimation(forKey: "sweep")
            return
        }
        guard sweep.animation(forKey: "sweep") == nil else { return }

        let start = CABasicAnimation(keyPath: "startPoint")
        start.fromValue = CGPoint(x: -0.6, y: 0.5)
        start.toValue = CGPoint(x: 1.0, y: 0.5)
        let end = CABasicAnimation(keyPath: "endPoint")
        end.fromValue = CGPoint(x: 0, y: 0.5)
        end.toValue = CGPoint(x: 1.6, y: 0.5)
        let group = CAAnimationGroup()
        group.animations = [start, end]
        group.duration = period
        // swiftlint:disable:next repeat_forever - render-server CAAnimation gated on accessibilityReduceMotion and removed when off-window
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        group.timeOffset = Date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period)
        sweep.add(group, forKey: "sweep")
    }
}
