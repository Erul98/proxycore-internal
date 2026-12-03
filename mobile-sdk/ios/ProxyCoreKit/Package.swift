// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ProxyCoreKit",
    platforms: [
        .iOS(.v15),
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "ProxyCoreKit",
            targets: ["ProxyCoreKit"]
        )
    ],
    targets: [
        .target(
            name: "ProxyCoreKit",
            path: "Sources/ProxyCoreKit"
        ),
        .testTarget(
            name: "ProxyCoreKitTests",
            dependencies: ["ProxyCoreKit"],
            path: "Tests/ProxyCoreKitTests"
        )
    ]
)
