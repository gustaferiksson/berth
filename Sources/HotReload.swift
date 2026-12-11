import SwiftUI

extension View {
    #if DEBUG
    func hotReloadable() -> some View {
        modifier(HotReloadable())
    }
    #else
    func hotReloadable() -> some View {
        self
    }
    #endif
}

#if DEBUG
private struct HotReloadable: ViewModifier {
    @State private var generation = 0

    func body(content: Content) -> some View {
        content
            // InjectionLite posts this after each injection; a new identity reruns every body below, unchanged ones included.
            .id(generation)
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("INJECTION_BUNDLE_NOTIFICATION"))) { _ in generation += 1 }
    }
}
#endif
