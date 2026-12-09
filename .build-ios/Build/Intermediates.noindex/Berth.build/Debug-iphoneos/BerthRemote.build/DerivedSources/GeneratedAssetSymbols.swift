import Foundation
#if canImport(DeveloperToolsSupport)
import DeveloperToolsSupport
#endif

#if SWIFT_PACKAGE
private let resourceBundle = Foundation.Bundle.module
#else
private class ResourceBundleClass {}
private let resourceBundle = Foundation.Bundle(for: ResourceBundleClass.self)
#endif

// MARK: - Color Symbols -

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension DeveloperToolsSupport.ColorResource {

}

// MARK: - Image Symbols -

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension DeveloperToolsSupport.ImageResource {

    /// The "HarnessAntigravity" asset catalog image resource.
    static let harnessAntigravity = DeveloperToolsSupport.ImageResource(name: "HarnessAntigravity", bundle: resourceBundle)

    /// The "HarnessClaude" asset catalog image resource.
    static let harnessClaude = DeveloperToolsSupport.ImageResource(name: "HarnessClaude", bundle: resourceBundle)

    /// The "HarnessCodex" asset catalog image resource.
    static let harnessCodex = DeveloperToolsSupport.ImageResource(name: "HarnessCodex", bundle: resourceBundle)

    /// The "octicon-check-16" asset catalog image resource.
    static let octiconCheck16 = DeveloperToolsSupport.ImageResource(name: "octicon-check-16", bundle: resourceBundle)

    /// The "octicon-check-24" asset catalog image resource.
    static let octiconCheck24 = DeveloperToolsSupport.ImageResource(name: "octicon-check-24", bundle: resourceBundle)

    /// The "octicon-comment-16" asset catalog image resource.
    static let octiconComment16 = DeveloperToolsSupport.ImageResource(name: "octicon-comment-16", bundle: resourceBundle)

    /// The "octicon-comment-24" asset catalog image resource.
    static let octiconComment24 = DeveloperToolsSupport.ImageResource(name: "octicon-comment-24", bundle: resourceBundle)

    /// The "octicon-dot-fill-16" asset catalog image resource.
    static let octiconDotFill16 = DeveloperToolsSupport.ImageResource(name: "octicon-dot-fill-16", bundle: resourceBundle)

    /// The "octicon-dot-fill-24" asset catalog image resource.
    static let octiconDotFill24 = DeveloperToolsSupport.ImageResource(name: "octicon-dot-fill-24", bundle: resourceBundle)

    /// The "octicon-git-branch-16" asset catalog image resource.
    static let octiconGitBranch16 = DeveloperToolsSupport.ImageResource(name: "octicon-git-branch-16", bundle: resourceBundle)

    /// The "octicon-git-branch-24" asset catalog image resource.
    static let octiconGitBranch24 = DeveloperToolsSupport.ImageResource(name: "octicon-git-branch-24", bundle: resourceBundle)

    /// The "octicon-git-merge-16" asset catalog image resource.
    static let octiconGitMerge16 = DeveloperToolsSupport.ImageResource(name: "octicon-git-merge-16", bundle: resourceBundle)

    /// The "octicon-git-merge-24" asset catalog image resource.
    static let octiconGitMerge24 = DeveloperToolsSupport.ImageResource(name: "octicon-git-merge-24", bundle: resourceBundle)

    /// The "octicon-git-merge-queue-16" asset catalog image resource.
    static let octiconGitMergeQueue16 = DeveloperToolsSupport.ImageResource(name: "octicon-git-merge-queue-16", bundle: resourceBundle)

    /// The "octicon-git-merge-queue-24" asset catalog image resource.
    static let octiconGitMergeQueue24 = DeveloperToolsSupport.ImageResource(name: "octicon-git-merge-queue-24", bundle: resourceBundle)

    /// The "octicon-git-pull-request-16" asset catalog image resource.
    static let octiconGitPullRequest16 = DeveloperToolsSupport.ImageResource(name: "octicon-git-pull-request-16", bundle: resourceBundle)

    /// The "octicon-git-pull-request-24" asset catalog image resource.
    static let octiconGitPullRequest24 = DeveloperToolsSupport.ImageResource(name: "octicon-git-pull-request-24", bundle: resourceBundle)

    /// The "octicon-git-pull-request-closed-16" asset catalog image resource.
    static let octiconGitPullRequestClosed16 = DeveloperToolsSupport.ImageResource(name: "octicon-git-pull-request-closed-16", bundle: resourceBundle)

    /// The "octicon-git-pull-request-closed-24" asset catalog image resource.
    static let octiconGitPullRequestClosed24 = DeveloperToolsSupport.ImageResource(name: "octicon-git-pull-request-closed-24", bundle: resourceBundle)

    /// The "octicon-git-pull-request-draft-16" asset catalog image resource.
    static let octiconGitPullRequestDraft16 = DeveloperToolsSupport.ImageResource(name: "octicon-git-pull-request-draft-16", bundle: resourceBundle)

    /// The "octicon-git-pull-request-draft-24" asset catalog image resource.
    static let octiconGitPullRequestDraft24 = DeveloperToolsSupport.ImageResource(name: "octicon-git-pull-request-draft-24", bundle: resourceBundle)

    /// The "octicon-issue-closed-16" asset catalog image resource.
    static let octiconIssueClosed16 = DeveloperToolsSupport.ImageResource(name: "octicon-issue-closed-16", bundle: resourceBundle)

    /// The "octicon-issue-closed-24" asset catalog image resource.
    static let octiconIssueClosed24 = DeveloperToolsSupport.ImageResource(name: "octicon-issue-closed-24", bundle: resourceBundle)

    /// The "octicon-issue-draft-16" asset catalog image resource.
    static let octiconIssueDraft16 = DeveloperToolsSupport.ImageResource(name: "octicon-issue-draft-16", bundle: resourceBundle)

    /// The "octicon-issue-draft-24" asset catalog image resource.
    static let octiconIssueDraft24 = DeveloperToolsSupport.ImageResource(name: "octicon-issue-draft-24", bundle: resourceBundle)

    /// The "octicon-issue-opened-16" asset catalog image resource.
    static let octiconIssueOpened16 = DeveloperToolsSupport.ImageResource(name: "octicon-issue-opened-16", bundle: resourceBundle)

    /// The "octicon-issue-opened-24" asset catalog image resource.
    static let octiconIssueOpened24 = DeveloperToolsSupport.ImageResource(name: "octicon-issue-opened-24", bundle: resourceBundle)

    /// The "octicon-skip-16" asset catalog image resource.
    static let octiconSkip16 = DeveloperToolsSupport.ImageResource(name: "octicon-skip-16", bundle: resourceBundle)

    /// The "octicon-skip-24" asset catalog image resource.
    static let octiconSkip24 = DeveloperToolsSupport.ImageResource(name: "octicon-skip-24", bundle: resourceBundle)

    /// The "octicon-x-16" asset catalog image resource.
    static let octiconX16 = DeveloperToolsSupport.ImageResource(name: "octicon-x-16", bundle: resourceBundle)

    /// The "octicon-x-24" asset catalog image resource.
    static let octiconX24 = DeveloperToolsSupport.ImageResource(name: "octicon-x-24", bundle: resourceBundle)

}

