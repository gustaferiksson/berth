/// The modes a program has switched on, for a terminal that connects after the sequences that set them left the scrollback.
struct TerminalModes {
    private static let escape: UInt8 = 0x1B
    private static let alternateScreens: Set = [47, 1047, 1049]
    private static let transient: Set = [3, 2026]
    private static let longestSequence = 64

    private var modes: [Int: Bool] = [:]
    private var keyboardFlags: [Int] = []
    private var partial: [UInt8] = []

    var restoring: [UInt8] {
        let ordered = modes.sorted { lhs, rhs in
            let isScreen = (Self.alternateScreens.contains(lhs.key), Self.alternateScreens.contains(rhs.key))
            return isScreen.0 == isScreen.1 ? lhs.key < rhs.key : isScreen.0
        }
        let sequences = ordered.map { "\u{1B}[?\($0.key)\($0.value ? "h" : "l")" } + (keyboardFlags.last.map { ["\u{1B}[=\($0);1u"] } ?? [])
        return Array(sequences.joined().utf8)
    }

    mutating func read(_ bytes: [UInt8]) {
        let input = partial + bytes
        partial = []
        var index = input.startIndex
        while let start = input[index...].firstIndex(of: Self.escape) {
            guard start + 1 < input.endIndex else {
                partial = [Self.escape]
                return
            }

            index = start + 1
            if input[index] == UInt8(ascii: "c") { (modes, keyboardFlags) = ([:], []) }
            guard input[index] == UInt8(ascii: "[") else { continue }
            guard let end = input[(index + 1)...].firstIndex(where: { (0x40...0x7E).contains($0) }) else {
                if input.endIndex - start <= Self.longestSequence { partial = Array(input[start...]) }
                return
            }

            apply(String(decoding: input[(index + 1)..<end], as: UTF8.self), final: input[end])
            index = end + 1
        }
    }

    private mutating func apply(_ parameters: String, final: UInt8) {
        let numbers = parameters.dropFirst().split(separator: ";").compactMap { Int($0) }
        switch (parameters.first, final) {
        case ("?", UInt8(ascii: "h")), ("?", UInt8(ascii: "l")):
            for mode in numbers where !Self.transient.contains(mode) { modes[mode] = final == UInt8(ascii: "h") }

        case (">", UInt8(ascii: "u")):
            keyboardFlags.append(numbers.first ?? 0)

        case ("<", UInt8(ascii: "u")):
            keyboardFlags.removeLast(min(numbers.first ?? 1, keyboardFlags.count))

        case ("=", UInt8(ascii: "u")):
            let current = keyboardFlags.popLast() ?? 0
            let flags = numbers.first ?? 0
            let operation = numbers.count > 1 ? numbers[1] : 1
            keyboardFlags.append(operation == 2 ? current | flags : operation == 3 ? current & ~flags : flags)

        default:
            return
        }
    }
}
