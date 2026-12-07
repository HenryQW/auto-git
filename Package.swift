// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AutoGit",
    platforms: [.macOS("14.0")],
    targets: [
        .target(name: "AutoGitCore"),
        .executableTarget(name: "AutoGit", dependencies: ["AutoGitCore"]),
        .testTarget(name: "AutoGitCoreTests", dependencies: ["AutoGitCore"]),
    ],
    swiftLanguageModes: [.v6]
)
