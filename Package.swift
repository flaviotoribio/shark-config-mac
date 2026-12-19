// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SharkConfig",
    platforms: [.macOS("15.0")],
    targets: [
        .target(name: "SharkKit"),
        .executableTarget(name: "sharkctl", dependencies: ["SharkKit"]),
        .executableTarget(name: "SharkConfig", dependencies: ["SharkKit"]),
        .testTarget(
            name: "SharkKitTests",
            dependencies: ["SharkKit"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "sharkctlTests", dependencies: ["sharkctl"]),
    ]
)
