// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "DJBOXNative",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "DJBOXNative", targets: ["DJBOXNative"]),
    ],
    targets: [
        .target(name: "DJBOXCore", path: "Sources/DJBOXCore"),
        .executableTarget(name: "DJBOXNative", dependencies: ["DJBOXCore"], path: "Sources/DJBOXNative"),
        .testTarget(name: "DJBOXCoreTests", dependencies: ["DJBOXCore"], path: "Tests/DJBOXCoreTests"),
    ]
)
