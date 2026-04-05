// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GroovyBox",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "GroovyBox",
            path: "Sources/GroovyBox"
        ),
        .testTarget(
            name: "GroovyBoxTests",
            dependencies: ["GroovyBox"],
            path: "Tests/GroovyBoxTests"
        ),
    ]
)
