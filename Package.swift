// swift-tools-version: 6.0
import PackageDescription

// The release benchmark lives in its own test target because GroovyBoxTests
// does not build in `-c release` (DEBUG-only helpers), and `swift test`
// builds every test target. With GROOVY_BENCH=1 only the benchmark target
// is declared:
//   GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark
import Foundation
let benchOnly = ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1"

// Debug builds are optimised (Swift -O with debug asserts kept, C++ -O2), so
// the test suite runs in about 10 s instead of about 200 s: -Onone per-sample
// loops are slow on their own and, run in parallel, serialise on a global
// lock in the Swift runtime's type-metadata cache. Configuration stays debug,
// so `#if DEBUG`, `@testable import` and the C++ allocation counter still
// work. GROOVY_ONONE=1 builds unoptimised for debugging in lldb (changes the
// build graph, so it forces a rebuild). The Xcode project is unaffected.
let optimiseDebug = ProcessInfo.processInfo.environment["GROOVY_ONONE"] != "1"
let swiftDebugOpt: [SwiftSetting] = optimiseDebug
    ? [.unsafeFlags(["-O", "-assert-config", "Debug"], .when(configuration: .debug))] : []
let swiftTestOpt: [SwiftSetting] = optimiseDebug
    ? [.unsafeFlags(["-O"], .when(configuration: .debug))] : []
let cxxDebugOpt: [CXXSetting] = optimiseDebug
    ? [.unsafeFlags(["-O2"], .when(configuration: .debug))] : []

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
        path: "Tests/GroovyBoxTests",
        // The stored C++ renders: read and written through #filePath
        // (FixtureIO), never as resources.
        exclude: ["Fixtures"],
        swiftSettings: swiftTestOpt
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
            cxxSettings: cxxDebugOpt + [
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
            path: "Sources/GroovyBox",
            // The licence and credits for About > Acknowledgements: a byte
            // copy of the root NOTICE (SwiftPM cannot reach outside the
            // target folder; AboutInfoTests pins the copy). AppIcon.png is
            // a copy of the 512 pt app icon, so an unbundled `swift run`
            // shows it in the Dock and the About window (pinned too).
            resources: [.copy("Resources/NOTICE"), .copy("Resources/AppIcon.png")],
            swiftSettings: swiftDebugOpt
        ),
    ] + testTargets,
    cxxLanguageStandard: .cxx20
)
