import Foundation

public enum SessionRowElement: String, Codable, CaseIterable, Sendable {
    case repository, branch, age, lastActivity, statusText, pullRequest, flag, contextRing, harness
}

public enum SessionRowSlot: String, CaseIterable, Sendable {
    case above, title, below
}

public struct SessionRowLayout: Codable, Equatable, Sendable {
    public var above: [SessionRowElement]
    public var title: [SessionRowElement]
    public var below: [SessionRowElement]

    public static let key = "sidebarRowLayout"

    public static let standard = Self(above: [], title: [.flag, .contextRing, .pullRequest, .repository, .age], below: [])

    public init(above: [SessionRowElement] = [], title: [SessionRowElement] = [], below: [SessionRowElement] = []) {
        self.above = above
        self.title = title
        self.below = below
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var seen: Set<SessionRowElement> = []
        func slot(_ key: CodingKeys) -> [SessionRowElement] {
            let names = (try? container.decodeIfPresent([String].self, forKey: key)) ?? []
            return names.compactMap(SessionRowElement.init(rawValue:)).filter { seen.insert($0).inserted }
        }
        above = slot(.above)
        title = slot(.title)
        below = slot(.below)
    }

    public init(json: String) {
        self = json.data(using: .utf8).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? .standard
    }

    public init(legacySecondaryLine value: String) {
        switch value {
        case "repository": self.init(above: [.repository, .age], title: [.flag, .contextRing, .pullRequest], below: [.branch])
        case "activity": self.init(title: Self.standard.title, below: [.lastActivity])
        case "both": self.init(above: [.repository, .branch, .age], title: [.flag, .contextRing, .pullRequest], below: [.lastActivity])
        default: self = .standard
        }
    }

    public var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    public var extraLineCount: Int { [above, below].count { !$0.isEmpty } }

    public var unplaced: [SessionRowElement] { SessionRowElement.allCases.filter { slot(of: $0) == nil } }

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

    @discardableResult
    public mutating func drop(_ payload: String, to slot: SessionRowSlot?, before target: SessionRowElement? = nil) -> Bool {
        guard let element = SessionRowElement(rawValue: payload) else { return false }

        move(element, to: slot, before: target)
        return true
    }

    public mutating func move(_ element: SessionRowElement, to slot: SessionRowSlot?, before target: SessionRowElement? = nil) {
        guard element != target else { return }

        for existing in SessionRowSlot.allCases {
            set(elements(in: existing).filter { $0 != element }, in: existing)
        }
        guard let slot else { return }

        var elements = elements(in: slot)
        elements.insert(element, at: target.flatMap { elements.firstIndex(of: $0) } ?? elements.endIndex)
        set(elements, in: slot)
    }

    private mutating func set(_ elements: [SessionRowElement], in slot: SessionRowSlot) {
        switch slot {
        case .above: above = elements
        case .title: title = elements
        case .below: below = elements
        }
    }
}
