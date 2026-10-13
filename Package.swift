// swift-tools-version: 6.0
import PackageDescription

// The release benchmark lives in its own test target because GroovyBoxTests
// does not build in `-c release` (DEBUG-only helpers), and `swift test`
// builds every test target. With GROOVY_BENCH=1 only the benchmark target
// is declared:
//   GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark
import Foundation
let benchOnly = ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1"

let testTargets: [Target] = benchOnly ? [
    .testTarget(
        name: "GroovyBoxBench",
        dependencies: ["GroovyBox", "GroovyDSP"],
        path: "Tests/GroovyBoxBench"
    ),
] : [
    .testTarget(
        name: "GroovyBoxTests",
        dependencies: ["GroovyBox", "GroovyDSP"],
        path: "Tests/GroovyBoxTests"
    ),
    .testTarget(
        name: "GroovyBoxBench",
        dependencies: ["GroovyBox", "GroovyDSP"],
        path: "Tests/GroovyBoxBench"
    ),
]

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
        .target(
            name: "GroovyDSP",
            path: "Sources/GroovyDSP",
            publicHeadersPath: "include",
            cxxSettings: [
                // Debug-only allocation counter (replaces operator new);
                // never in release builds. See AllocCounter.cpp.
                .define("GDSP_ALLOC_COUNTER", .when(configuration: .debug)),
                .unsafeFlags(["-fno-exceptions", "-fno-rtti",
                              "-Wfunction-effects", "-Werror=function-effects",
                              "-ffp-contract=off"]),
            ]
        ),
        .executableTarget(
            name: "GroovyBox",
            dependencies: ["GroovyDSP"],
            path: "Sources/GroovyBox"
        ),
    ] + testTargets,
    cxxLanguageStandard: .cxx20
)
