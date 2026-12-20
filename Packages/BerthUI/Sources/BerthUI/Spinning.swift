import AppKit
import SwiftUI

public struct Spinning<Content: View>: NSViewRepresentable {
    let period: TimeInterval
    let isAnimating: Bool
    let content: Content

    public init(period: TimeInterval, isAnimating: Bool, @ViewBuilder content: () -> Content) {
        self.period = period
        self.isAnimating = isAnimating
        self.content = content()
    }

    public func makeNSView(context _: Context) -> SpinningView<Content> {
        SpinningView(content: content)
    }

    public func updateNSView(_ view: SpinningView<Content>, context: Context) {
        view.update(content: content, period: period, isAnimating: isAnimating && !context.environment.accessibilityReduceMotion)
    }
}

public final class SpinningView<Content: View>: NSView {
    private let host: NSHostingView<Content>
    private var period: TimeInterval = 1
    private var isAnimating = false
    private var spunSize = CGSize.zero

    init(content: Content) {
        host = NSHostingView(rootView: content)
        super.init(frame: .zero)
        wantsLayer = true
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        addSubview(host)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(content: Content, period: TimeInterval, isAnimating: Bool) {
        host.rootView = content
        if period != self.period {
            self.period = period
            host.layer?.removeAnimation(forKey: "spin")
        }
        self.isAnimating = isAnimating
        animate()
    }

    override public func layout() {
        super.layout()
        guard bounds.size != spunSize else { return }

        host.layer?.removeAnimation(forKey: "spin")
        animate()
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        animate()
    }

    override public func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    private func animate() {
        guard let layer = host.layer else { return }
        guard isAnimating, window != nil, !bounds.isEmpty else {
            layer.removeAnimation(forKey: "spin")
            return
        }
        guard layer.animation(forKey: "spin") == nil else { return }

        spunSize = bounds.size
        let center = CGPoint(x: (0.5 - layer.anchorPoint.x) * bounds.width, y: (0.5 - layer.anchorPoint.y) * bounds.height)
        let clockwise: CGFloat = layer.superlayer?.contentsAreFlipped() == true ? 1 : -1
        let animation = CAKeyframeAnimation(keyPath: "transform")
        animation.values = (0...36).map { step in
            let turned = CATransform3DRotate(CATransform3DMakeTranslation(center.x, center.y, 0), clockwise * CGFloat(step) * .pi / 18, 0, 0, 1)
            return NSValue(caTransform3D: CATransform3DTranslate(turned, -center.x, -center.y, 0))
        }
        animation.duration = period
        // swiftlint:disable:next repeat_forever - render-server CAAnimation gated on accessibilityReduceMotion and removed when off-window
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.timeOffset = Date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period)
        layer.add(animation, forKey: "spin")
    }
}
