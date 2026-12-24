// swift-tools-version: 6.2
import PackageDescription

// Run tests with scripts/test. A plain `swift test` passes without running anything
// when only the Command Line Tools are installed.
let package = Package(
    name: "BetterNotes",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "BetterNotesCore"),
        .target(name: "BetterNotesUI", dependencies: ["BetterNotesCore"]),
        .executableTarget(name: "BetterNotes", dependencies: ["BetterNotesUI"]),
        .executableTarget(name: "BetterNotesBench", dependencies: ["BetterNotesCore"]),
        .testTarget(name: "BetterNotesCoreTests", dependencies: ["BetterNotesCore"]),
        .testTarget(name: "BetterNotesUITests", dependencies: ["BetterNotesUI"]),
    ]
)
