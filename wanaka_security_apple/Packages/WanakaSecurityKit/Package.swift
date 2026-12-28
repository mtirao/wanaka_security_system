// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WanakaSecurityKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "WanakaSecurityKit",
            targets: ["WanakaSecurityKit"]
        ),
    ],
    targets: [
        .target(
            name: "WanakaSecurityKit",
            path: "Sources/WanakaSecurityKit"
        ),
        .testTarget(
            name: "WanakaSecurityKitTests",
            dependencies: ["WanakaSecurityKit"],
            path: "Tests/WanakaSecurityKitTests"
        ),
    ]
)
