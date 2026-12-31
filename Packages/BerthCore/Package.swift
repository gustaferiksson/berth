// swift-tools-version: 6.2
import PackageDescription

let strict: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("ImmutableWeakCaptures"),
    .treatAllWarnings(as: .error),
]

let package = Package(
    name: "BerthCore",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "BerthCore", targets: ["BerthCore"]),
        .executable(name: "berth-host", targets: ["berth-host"]),
        .executable(name: "berth-cli", targets: ["berth-cli"]),
        .executable(name: "berth-simhelper", targets: ["berth-simhelper"]),
        .library(name: "GhosttyVt", targets: ["GhosttyVt"]),
    ],
    dependencies: [
        .package(url: "https://github.com/tree-sitter/swift-tree-sitter", revision: "08ef81eb8620617b55b08868126707ad72bf754f"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-typescript", exact: "0.23.2"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-javascript", exact: "0.23.1"),
    ],
    targets: [
        .target(name: "BerthCore", swiftSettings: strict),
        .binaryTarget(
            name: "GhosttyVt",
            url: "https://tip.files.ghostty.org/4ec11bdae3f03915107a4903ec0b3ad8e9725e1f/ghostty-vt.xcframework.zip",
            checksum: "3f88051201392beb5c9932cb811aef56b3771d9e4a184b7e9131ee36f2134aba"
        ),
        .executableTarget(name: "berth-host", dependencies: ["BerthCore", "GhosttyVt"], swiftSettings: strict, linkerSettings: [.linkedLibrary("c++")]),
        .executableTarget(name: "berth-cli", dependencies: ["BerthCore"], swiftSettings: strict),
        .executableTarget(name: "berth-simhelper", dependencies: ["BerthCore"], swiftSettings: strict + [.swiftLanguageMode(.v5)]),
        .testTarget(
            name: "BerthCoreTests",
            dependencies: [
                "BerthCore",
                .product(name: "SwiftTreeSitter", package: "swift-tree-sitter"),
                .product(name: "TreeSitterTypeScript", package: "tree-sitter-typescript"),
                .product(name: "TreeSitterJavaScript", package: "tree-sitter-javascript"),
            ],
            resources: [.copy("Fixtures")],
            swiftSettings: strict
        ),
    ]
)
