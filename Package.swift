// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GroovyBox",
    platforms: [.macOS(.v14)],
    products: [
        // Named to match the Xcode app target's PRODUCT_NAME, so an
        // unbundled `swift run` shows "Polytope" in the menu bar and window
        // title. The module stays GroovyBox (tests `@testable import` it).
        .executable(name: "Polytope", targets: ["GroovyBox"]),
    ],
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
