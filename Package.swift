// swift-tools-version: 6.2
import PackageDescription

// FileMateCore holds every rule and file decision and has no UI, so it builds and
// tests on any Swift platform. The app target needs SwiftUI and exists on macOS only.
var targets: [Target] = [
    .target(name: "FileMateCore", swiftSettings: [.unsafeFlags(["-Osize"], .when(configuration: .release))]),
    .testTarget(name: "FileMateCoreTests", dependencies: ["FileMateCore"]),
]
var products: [Product] = [.library(name: "FileMateCore", targets: ["FileMateCore"])]

#if os(macOS)
targets.append(
    .executableTarget(
        name: "FileMate",
        dependencies: ["FileMateCore"],
        swiftSettings: [.unsafeFlags(["-Osize"], .when(configuration: .release))]
    )
)
targets.append(.testTarget(name: "FileMateTests", dependencies: ["FileMate"]))
products.append(.executable(name: "FileMate", targets: ["FileMate"]))
#else
targets.append(.systemLibrary(name: "CLinux", pkgConfig: "sqlite3"))
targets[0].dependencies.append("CLinux")
#endif

let package = Package(
    name: "FileMate",
    platforms: [.macOS(.v26)],
    products: products,
    targets: targets,
    swiftLanguageModes: [.v6]
)
