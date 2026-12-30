// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CheAppleMailMCP",
    platforms: [.macOS("26.0")],
    dependencies: [
        // The maintainer's tools (#900): the version tests use the same rules as scripts/release.sh. Not linked into
        // the server binary.
        .package(path: "Tools"),
        .package(url: "https://github.com/PsychQuant/che-mcp-kit-swift.git", .upToNextMinor(from: "0.3.0")),
        // Direct SMTP/IMAP transport (#742). Pinned to the commit of its 1.17.0 tag, not to the
        // version: SwiftMail itself pins swift-nio-imap to a revision, and SwiftPM refuses a version
        // requirement on a package with a revision dependency.
        //
        // The macOS 26 floor above comes from this dependency. SwiftMail needs macOS 15, and below
        // macOS 26 the release binary hard-links libswiftCompatibilitySpan.dylib (NIOCore and
        // swift-collections use RawSpan), which macOS 15 does not have; from macOS 26 it is part of
        // the system. Lowering the floor needs that library shipped next to the binary (#742).
        .package(url: "https://github.com/Cocoanetics/SwiftMail.git", revision: "17e85ded3f249ae8c2d2a2bdeeb67c11e59ba9f6")
    ],
    targets: [
        // The live-check record (#816): reader, checker and page generator of docs/live-checks.csv.
        // Not linked into the server binary; the guard test and LiveChecksTool use it.
        .target(
            name: "LiveChecks",
            path: "Sources/LiveChecks"
        ),
        .executableTarget(
            name: "LiveChecksTool",
            dependencies: ["LiveChecks"],
            path: "Sources/LiveChecksTool"
        ),
        .target(
            name: "MailSQLite",
            path: "Sources/MailSQLite",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        // `--draft-review` (#900): reads captured mails, offline.
        .target(
            name: "DraftReview",
            path: "Sources/DraftReview"
        ),
        // `--archive-registry` and `--archive-distribution` (#900): the registered archive folders, offline.
        .target(
            name: "ArchiveTree",
            path: "Sources/ArchiveTree"
        ),
        .executableTarget(
            name: "CheAppleMailMCP",
            dependencies: [
                "ArchiveTree",
                "DraftReview",
                .product(name: "CheMCPKit", package: "che-mcp-kit-swift"),
                .product(name: "SwiftMail", package: "SwiftMail"),
                "MailSQLite"
            ],
            path: "Sources/CheAppleMailMCP",
            // Entitlements.plist is consumed by scripts/sign-and-notarize.sh at
            // release time, not compiled — exclude it so SwiftPM doesn't warn
            // about an unhandled resource (#211).
            exclude: ["Entitlements.plist"]
        ),
        .testTarget(
            name: "MailSQLiteTests",
            dependencies: ["MailSQLite"],
            path: "Tests/MailSQLiteTests"
        ),
        .testTarget(
            name: "ArchiveTreeTests",
            dependencies: ["ArchiveTree"],
            path: "Tests/ArchiveTreeTests"
        ),
        .testTarget(
            name: "DraftReviewTests",
            dependencies: ["DraftReview"],
            path: "Tests/DraftReviewTests"
        ),
        .testTarget(
            name: "LiveChecksTests",
            // LiveChecksTool too, so the tests can run the built command (#816).
            dependencies: ["LiveChecks", "LiveChecksTool"],
            path: "Tests/LiveChecksTests",
            exclude: ["Fixtures"]
        ),
        .testTarget(
            name: "CheAppleMailMCPTests",
            dependencies: ["CheAppleMailMCP", "LiveChecks", .product(name: "SwiftMail", package: "SwiftMail"),
                           .product(name: "ReleaseTools", package: "Tools"),
                           // Not linked: the packaging tests run it.
                           .product(name: "ReleaseTool", package: "Tools")],
            path: "Tests/CheAppleMailMCPTests",
            // Synthetic ndjson inputs for the mail-log tests (#465) are read via
            // #filePath, not bundled — exclude so SwiftPM does not warn about them.
            exclude: ["Fixtures"]
        )
    ]
)
