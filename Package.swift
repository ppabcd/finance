// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Finance",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Finance",
            path: "Sources/Finance"
        ),
        .testTarget(
            name: "FinanceTests",
            dependencies: ["Finance"],
            path: "Tests/FinanceTests"
        ),
    ]
)
