// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Lintless",
    platforms: [.macOS("26.0")],
    targets: [
        .target(
            name: "LintlessCore",
            path: "Sources/LintlessCore"
        ),
        .executableTarget(
            name: "Lintless",
            dependencies: ["LintlessCore"],
            path: "Sources/Lintless",
            swiftSettings: [.defaultIsolation(MainActor.self)],
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .executableTarget(
            name: "LintlessAgent",
            dependencies: ["LintlessCore"],
            path: "Sources/LintlessAgent"
        ),
        .testTarget(
            name: "LintlessCoreTests",
            dependencies: ["LintlessCore"],
            path: "Tests/LintlessCoreTests"
        ),
    ]
)
