import BerthCore

extension Snapshot {
    static let busyRecaps = [
        "rounding": "Reconciled 212 of 214 entries and flagged two settlement mismatches for review.",
        "passed": "Pagination now fetches pages until the cursor is empty, and the new tests pass.",
        "export-api": "Added the endpoint and its CSV writer; next is the cutoff handling in the tests.",
        "export-tests": "Two settlement cutoff cases still fail on the last day of the month.",
        "invoice-copy": "Reworded the adjustment line and kept the legal footer unchanged.",
        "web-needs": "Which of the two checkout flows should the flaky test cover first?",
        "web-unread": "The walkthrough now has four steps and the screenshots are refreshed.",
        "infra-working": "Rotating the staging database credentials one service at a time.",
        "api-needs": "Found the mismatch in how the raw body is read before signing.",
        "docs-unread": "Wrote the recovery steps and linked them from the export guide.",
    ]

    static let busyLiveLines: [String: LiveLine] = [
        "busy-rounding": .waitsFor("Wants to run ./scripts/export.sh"),
        "busy-web-needs": .waitsFor("Which checkout flow should the test cover first?"),
        "busy-infra-working": .doing("Editing staging.tfvars"),
        "busy-mobile-working": .doing("Running xcodebuild"),
    ]
}
