/// An ordered list whose element ids are unique. Adding an id that is already present is a no-op: the first element wins.
public struct UniqueList<Element: Identifiable>: RandomAccessCollection {
    private var elements: [Element] = []

    public init() {}

    public init(_ source: some Sequence<Element>) {
        replaceAll(source)
    }

    public var startIndex: Int { elements.startIndex }
    public var endIndex: Int { elements.endIndex }

    public subscript(position: Int) -> Element {
        get { elements[position] }
        set {
            guard newValue.id == elements[position].id else { return }

            elements[position] = newValue
        }
    }

    @discardableResult
    public mutating func append(_ element: Element) -> Bool {
        insert(element, at: elements.endIndex)
    }

    @discardableResult
    public mutating func insert(_ element: Element, at index: Int) -> Bool {
        guard !elements.contains(where: { $0.id == element.id }) else { return false }

        elements.insert(element, at: index)
        return true
    }

    public mutating func remove(id: Element.ID) {
        elements.removeAll { $0.id == id }
    }

    public mutating func replaceAll(_ source: some Sequence<Element>) {
        var seen = Set<Element.ID>()
        elements = source.filter { seen.insert($0.id).inserted }
    }
}
