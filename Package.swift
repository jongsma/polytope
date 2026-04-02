// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GroovyBox",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/pvieito/PythonKit.git", branch: "master"),
    ],
    targets: [
        .executableTarget(
            name: "GroovyBox",
            dependencies: ["PythonKit"],
            path: "Sources/GroovyBox",
            exclude: ["Resources"]
        ),
        .testTarget(
            name: "GroovyBoxTests",
            dependencies: ["GroovyBox"],
            path: "Tests/GroovyBoxTests"
        ),
    ]
)
