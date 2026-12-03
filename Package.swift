// swift-tools-version: 5.9
import PackageDescription
import Foundation

let coreOnly = ProcessInfo.processInfo.environment["STARLIGHT_CORE_ONLY"] == "1"
var products: [Product] = [.library(name: "StarlightCore", targets: ["StarlightCore"])]
var targets: [Target] = [.target(name: "StarlightCore"), .testTarget(name: "StarlightCoreTests", dependencies: ["StarlightCore"])]
if !coreOnly {
    products.append(.executable(name: "Starlight", targets: ["StarlightApp"]))
    targets.append(.executableTarget(
        name: "StarlightApp",
        dependencies: [
            "StarlightCore",
            .product(name: "MarkdownEngine", package: "swift-markdown-engine"),
            .product(name: "Sparkle", package: "Sparkle"),
        ],
        // bundle.py embeds Sparkle.framework in Starlight.app/Contents/Frameworks.
        linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
    ))
}
let package = Package(
    name: "Starlight", platforms: [.macOS(.v14)], products: products,
    dependencies: coreOnly ? [] : [
        .package(path: "Vendor/swift-markdown-engine"),
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: targets
)
