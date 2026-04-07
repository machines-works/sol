// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "sol",
    platforms: [.macOS(.v15)],
    targets: [
        .target(
            name: "SolKit",
            path: "Sources/SolKit"
        ),
        .executableTarget(
            name: "sol",
            dependencies: ["SolKit"],
            path: "Sources/sol"
        ),
    ]
)
