// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Verso",
    platforms: [.macOS(.v26)],
    targets: [
        // Storage, parsing, scheduling and the watch engine. No interface, so all of it can be tested directly.
        .target(name: "VersoCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        // The floating icon, the panel and everything else you can see.
        .target(name: "VersoUI", dependencies: ["VersoCore"]),
        .executableTarget(name: "Verso", dependencies: ["VersoUI"]),
        // The `verso` command: hands alerts, ideas, tasks and reminders to the app.
        .executableTarget(name: "verso-cli", dependencies: ["VersoCore"]),
        // Developer tool: drives the real windows with throwaway data and takes pictures of them.
        .executableTarget(name: "VersoCheck", dependencies: ["VersoUI"]),
        .testTarget(name: "VersoLogicTests", dependencies: ["VersoCore"]),
        .testTarget(name: "VersoStorageTests", dependencies: ["VersoCore"]),
        .testTarget(name: "VersoIconTests", dependencies: ["VersoUI"]),
    ]
)
