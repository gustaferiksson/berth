// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "BerthHotReload",
    platforms: [.macOS(.v14)],
    products: [.library(name: "BerthHotReload", type: .dynamic, targets: ["BerthHotReload", "BerthHotReloadBoot"])],
    dependencies: [.package(url: "https://github.com/johnno1962/InjectionLite", exact: "3.0.4")],
    targets: [
        .target(name: "BerthHotReload", dependencies: ["InjectionLite"]),
        .target(name: "BerthHotReloadBoot", dependencies: ["BerthHotReload"]),
    ]
)
