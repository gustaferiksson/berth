import SwiftUI

public enum PillKind {
    case pullRequest
    case issue

    public var shape: AnyShape {
        self == .pullRequest ? AnyShape(.rect(cornerRadius: 4)) : AnyShape(.capsule)
    }
}
