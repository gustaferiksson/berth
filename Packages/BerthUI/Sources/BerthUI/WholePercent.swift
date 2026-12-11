import Foundation

public struct WholePercent: FormatStyle {
    public func format(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }
}

extension FormatStyle where Self == WholePercent {
    public static var wholePercent: WholePercent { WholePercent() }
}
