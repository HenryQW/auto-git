// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PRAutoApprove",
    platforms: [.macOS("14.0")],
    targets: [
        .target(name: "PRAutoApproveCore"),
        .executableTarget(name: "PRAutoApprove", dependencies: ["PRAutoApproveCore"]),
        .testTarget(name: "PRAutoApproveCoreTests", dependencies: ["PRAutoApproveCore"]),
    ],
    swiftLanguageModes: [.v6]
)
