// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BloodSwiftKit",
    platforms: [
        .macOS(.v15),
    ],
    products: [
        .library(name: "BloodSwiftKit", type: .static, targets: ["BloodSwiftKit"]),
    ],
    targets: [
        .target(
            name: "BloodSwiftKit",
            path: "Sources/BloodSwiftKit"
        ),
        .testTarget(
            name: "BloodSwiftKitTests",
            dependencies: ["BloodSwiftKit"],
            path: "Tests/BloodSwiftKitTests"
        ),
    ]
)
