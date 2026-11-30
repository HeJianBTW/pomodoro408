// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Pomodoro408Core",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "Pomodoro408Core",
            targets: ["Pomodoro408Core"]
        )
    ],
    targets: [
        .target(
            name: "Pomodoro408Core"
        ),
        .testTarget(
            name: "Pomodoro408CoreTests",
            dependencies: ["Pomodoro408Core"]
        )
    ]
)
