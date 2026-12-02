import Foundation

public enum SessionRowElement: String, Codable, CaseIterable, Sendable {
    case status, title, repository, branch, age, lastActivity, statusText, pullRequest, flag, contextRing, harness, space

    public var isText: Bool { [.repository, .branch, .lastActivity, .statusText].contains(self) }

    public var isMovable: Bool { self != .title }

    public var isRepeatable: Bool { self == .space }
}

public enum SessionRowSlot: String, CaseIterable, Sendable {
    case above, title, below
}

public struct SessionRowLayout: Codable, Equatable, Sendable {
    public var above: [SessionRowElement]
    public var title: [SessionRowElement]
    public var below: [SessionRowElement]

    public static let key = "sidebarRowLayout"

    public static let standard = Self(above: [], title: [.status, .title, .space, .flag, .contextRing, .pullRequest, .repository, .age], below: [])

    private static let version = 2

    private enum CodingKeys: String, CodingKey {
        case version, above, title, below
    }

    public init(above: [SessionRowElement] = [], title: [SessionRowElement] = [.status, .title, .space], below: [SessionRowElement] = []) {
        self.above = above
        self.title = title
        self.below = below
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = (try? container.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        var seen: Set<SessionRowElement> = []
        func slot(_ key: CodingKeys) -> [SessionRowElement] {
            let names = (try? container.decodeIfPresent([String].self, forKey: key)) ?? []
            return names.compactMap(SessionRowElement.init(rawValue:)).filter { $0.isRepeatable || seen.insert($0).inserted }
        }
        let above = slot(.above)
        let title = slot(.title)
        let below = slot(.below)
        guard version >= Self.version else {
            self.init(legacyAbove: above, title: title, below: below)
            return
        }

        self.init(
            above: above.filter { $0 != .title },
            title: title.contains(.title) ? title : [.title] + title,
            below: below.filter { $0 != .title }
        )
    }

    public init(json: String) {
        self = json.data(using: .utf8).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? .standard
    }

    public init(legacySecondaryLine value: String) {
        switch value {
        case "repository": self.init(legacyAbove: [.repository, .age], title: [.flag, .contextRing, .pullRequest], below: [.branch])
        case "activity": self.init(legacyAbove: [], title: [.flag, .contextRing, .pullRequest, .repository, .age], below: [.lastActivity])
        case "both": self.init(legacyAbove: [.repository, .branch, .age], title: [.flag, .contextRing, .pullRequest], below: [.lastActivity])
        default: self = .standard
        }
    }

    private init(legacyAbove above: [SessionRowElement], title: [SessionRowElement], below: [SessionRowElement]) {
        func spaced(_ elements: [SessionRowElement]) -> [SessionRowElement] {
            elements.enumerated().flatMap { index, element in
                element.isText && elements.indices.contains(index + 1) && !elements[index + 1].isText ? [element, .space] : [element]
            }
        }
        self.init(above: spaced(above), title: [.status, .title, .space] + title, below: spaced(below))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.version, forKey: .version)
        try container.encode(above, forKey: .above)
        try container.encode(title, forKey: .title)
        try container.encode(below, forKey: .below)
    }

    public var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    public var extraLineCount: Int { [above, below].count { !$0.isEmpty } }

    public var unplaced: [SessionRowElement] { SessionRowElement.allCases.filter { $0.isMovable && !$0.isRepeatable && slot(of: $0) == nil } }

    public var reservesStatusColumn: Bool { SessionRowSlot.allCases.contains { elements(in: $0).first == .status } }

    public func contains(_ element: SessionRowElement) -> Bool { slot(of: element) != nil }

    public func slot(of element: SessionRowElement) -> SessionRowSlot? {
        SessionRowSlot.allCases.first { elements(in: $0).contains(element) }
    }

    public func elements(in slot: SessionRowSlot) -> [SessionRowElement] {
        switch slot {
        case .above: above
        case .title: title
        case .below: below
        }
    }

    public static func payload(_ slot: SessionRowSlot, _ index: Int) -> String { "\(slot.rawValue):\(index)" }

    @discardableResult
    public mutating func drop(_ payload: String, to slot: SessionRowSlot?, at index: Int) -> Bool {
        guard let (element, origin) = source(of: payload) else { return false }

        var index = index
        if let origin {
            var elements = elements(in: origin.slot)
            elements.remove(at: origin.index)
            set(elements, in: origin.slot)
            if origin.slot == slot, origin.index < index { index -= 1 }
        }
        guard let slot else { return true }

        var elements = elements(in: slot)
        elements.insert(element, at: min(max(index, 0), elements.count))
        set(elements, in: slot)
        return true
    }

    private func source(of payload: String) -> (SessionRowElement, (slot: SessionRowSlot, index: Int)?)? {
        if let element = SessionRowElement(rawValue: payload) {
            guard element.isMovable else { return nil }

            let origin = SessionRowSlot.allCases.lazy.compactMap { slot in elements(in: slot).firstIndex(of: element).map { (slot: slot, index: $0) } }.first
            return (element, element.isRepeatable ? nil : origin)
        }
        let parts = payload.split(separator: ":")
        guard parts.count == 2, let slot = SessionRowSlot(rawValue: String(parts[0])), let index = Int(parts[1]),
              elements(in: slot).indices.contains(index), elements(in: slot)[index].isMovable
        else { return nil }

        return (elements(in: slot)[index], (slot, index))
    }

    private mutating func set(_ elements: [SessionRowElement], in slot: SessionRowSlot) {
        switch slot {
        case .above: above = elements
        case .title: title = elements
        case .below: below = elements
        }
    }
}
