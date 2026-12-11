// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("ImmutableWeakCaptures"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .defaultIsolation(MainActor.self),
    .treatAllWarnings(as: .error),
]

let package = Package(
    name: "BerthUI",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "BerthUI", targets: ["BerthUI"]),
    ],
    dependencies: [
        .package(path: "../BerthCore"),
    ],
    targets: [
        .target(name: "BerthUI", dependencies: [.product(name: "BerthCore", package: "BerthCore")], swiftSettings: strict),
    ]
)
