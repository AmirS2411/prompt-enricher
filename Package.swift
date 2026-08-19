// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "PromptEnricher",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "PromptEnricher", targets: ["PromptEnricher"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.7.0")
    ],
    targets: [
        .executableTarget(
            name: "PromptEnricher",
            dependencies: [
                .product(name: "Sparkle", package: "Sparkle")
            ]
        )
    ]
)
