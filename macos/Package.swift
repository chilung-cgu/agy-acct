// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgyAcct",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "AgyAcctCore", targets: ["AgyAcctCore"]),
        .executable(name: "AgyAcctApp", targets: ["AgyAcctApp"]),
    ],
    targets: [
        .target(
            name: "AgyAcctCore",
            path: "Sources/AgyAcctCore"
        ),
        .executableTarget(
            name: "AgyAcctApp",
            dependencies: ["AgyAcctCore"],
            path: "Sources/AgyAcctApp"
        ),
        .testTarget(
            name: "AgyAcctCoreTests",
            dependencies: ["AgyAcctCore"],
            path: "Tests/AgyAcctCoreTests"
        ),
    ]
)
