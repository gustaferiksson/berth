import Foundation

public struct WholePercent: FormatStyle {
    public func format(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }
}

public extension FormatStyle where Self == WholePercent {
    static var wholePercent: WholePercent { WholePercent() }
}
