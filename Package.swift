// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "e2e",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .executable(name: "e2e", targets: ["e2e"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-subprocess.git", from: "0.2.1"),
    ],
    targets: [
        .executableTarget(
            name: "e2e",
            dependencies: [
                .product(name: "Subprocess", package: "swift-subprocess"),
            ],
            resources: [.copy("UI"), .copy("CHANGELOG.md"), .copy("Usage.md")]
        ),
        .testTarget(
            name: "E2ETests",
            dependencies: [
                "e2e",
            ]
        ),
        .testTarget(
            name: "E2EIntegrationTests",
            dependencies: [
                "e2e",
            ],
            resources: [
                .copy("Fixtures/fake-bin/df"),
                .copy("Fixtures/fake-bin/ssh"),
                .copy("Fixtures/fake-bin/rsync"),
                .copy("Fixtures/fake-bin/xcodebuild"),
            ]
        ),
    ]
)
