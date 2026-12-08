// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AutoGit",
    platforms: [.macOS("14.0")],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")],
    targets: [
        .target(name: "AutoGitCore"),
        .executableTarget(
            name: "AutoGit", dependencies: ["AutoGitCore", .product(name: "Sparkle", package: "Sparkle")],
            // `make app` puts Sparkle.framework in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .testTarget(name: "AutoGitCoreTests", dependencies: ["AutoGitCore"]),
    ],
    swiftLanguageModes: [.v6]
)
