// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SwiftyTube",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "SwiftyTube", type: .static, targets: ["SwiftyTube"])
    ],
    dependencies: [
        .package(url: "https://github.com/SwiftyMedia/SwiftyJS.git", exact: "0.0.1")
    ],
    targets: [
        .target(
            name: "SwiftyTube",
            dependencies: [.product(name: "SwiftyJS", package: "SwiftyJS")],
            path: "SwiftyTube",
            resources: [.copy("Resources/po_token.html"), .copy("Resources/player_configs.json")]
        ),
        .testTarget(name: "SwiftyTubeTests", dependencies: ["SwiftyTube"])
    ]
)
