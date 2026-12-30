// swift-tools-version: 6.0
import PackageDescription

// The maintainer's tools (#900). A package of its own, with no dependency, so that it also builds on the Linux
// runners of GitHub Actions; the server's package needs macOS. The server's tests use the ReleaseTools library.
let package = Package(
    name: "Tools",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "ReleaseTools", targets: ["ReleaseTools"]),
        .executable(name: "ReleaseTool", targets: ["ReleaseTool"]),
        .executable(name: "MailLogCheck", targets: ["MailLogCheck"])
    ],
    targets: [
        .target(name: "ReleaseTools"),
        .target(name: "InstallCheck", dependencies: ["ReleaseTools"]),
        .executableTarget(name: "ReleaseTool", dependencies: ["ReleaseTools", "InstallCheck"]),
        .target(name: "MailLogRules"),
        .executableTarget(name: "MailLogCheck", dependencies: ["MailLogRules", "ReleaseTools"]),
        .testTarget(name: "ReleaseToolsTests", dependencies: ["ReleaseTools", "InstallCheck", "MailLogRules", "ReleaseTool"])
    ]
)
