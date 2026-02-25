// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "e2e",
    targets: [
        .executableTarget(
            name: "e2e"
        ),
        .testTarget(
            name: "E2ETests",
            dependencies: ["e2e"]
        ),
        .testTarget(
            name: "E2EIntegrationTests",
            dependencies: ["e2e"],
            resources: [
                .copy("Fixtures/fake-bin/ssh"),
                .copy("Fixtures/fake-bin/rsync"),
            ]
        ),
    ]
)
