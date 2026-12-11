import Observation

@MainActor
@Observable
final class Derived<Value: Equatable> {
    private(set) var value: Value
    @ObservationIgnored private let derive: () -> Value

    init(_ derive: @escaping () -> Value) {
        self.derive = derive
        value = derive()
        observe()
    }

    private func observe() {
        let next = withObservationTracking(derive) { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        if next != value { value = next }
    }
}
