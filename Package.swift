// swift-tools-version: 6.0
import PackageDescription

// The Rust core is built separately by `scripts/build.sh`; SwiftPM only links
// the resulting static archive. `unsafeFlags` is fine here because Thermal is
// always the root package and is never consumed as a dependency.
let rustLibDir = "target/release"

let package = Package(
    name: "Thermal",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.4")
    ],
    targets: [
        .systemLibrary(name: "CThermal", path: "Sources/CThermal"),
        .executableTarget(
            name: "Thermal",
            dependencies: [
                "CThermal",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/Thermal",
            linkerSettings: [
                .unsafeFlags([
                    "-L\(rustLibDir)",
                    "-lthermal_core",
                    // SwiftPM only adds @loader_path, which resolves inside
                    // .build/release (where it copies Sparkle.framework next to
                    // the binary) but not in the assembled bundle, where the
                    // framework lives in Contents/Frameworks.
                    "-Xlinker", "-rpath",
                    "-Xlinker", "@executable_path/../Frameworks",
                ])
            ]
        ),
    ]
)
