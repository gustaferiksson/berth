import SwiftUI

public enum Octicon: String {
    case pullRequest = "git-pull-request"
    case pullRequestDraft = "git-pull-request-draft"
    case pullRequestClosed = "git-pull-request-closed"
    case merge = "git-merge"
    case mergeQueue = "git-merge-queue"
    case issueOpened = "issue-opened"
    case issueClosed = "issue-closed"
    case skip
    case check
    case x
    case dotFill = "dot-fill"
    case comment
    case branch = "git-branch"

    public func assetName(size: CGFloat = 16) -> String {
        "octicon-\(rawValue)-\(size > 16 ? 24 : 16)"
    }
}

public struct OcticonImage: View {
    let octicon: Octicon
    let size: CGFloat

    public init(_ octicon: Octicon, size: CGFloat = 12) {
        self.octicon = octicon
        self.size = size
    }

    public var body: some View {
        Image(octicon.assetName(size: size))
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
