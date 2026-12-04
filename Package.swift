// swift-tools-version: 5.9
import PackageDescription
import Foundation

let coreOnly = ProcessInfo.processInfo.environment["TODAY_CORE_ONLY"] == "1"
var products: [Product] = [.library(name: "TodayCore", targets: ["TodayCore"])]
var targets: [Target] = [.target(name: "TodayCore"), .testTarget(name: "TodayCoreTests", dependencies: ["TodayCore"])]
if !coreOnly {
    products.append(.executable(name: "Today", targets: ["TodayApp"]))
    targets.append(.executableTarget(
        name: "TodayApp",
        dependencies: [
            "TodayCore",
            .product(name: "MarkdownEngine", package: "swift-markdown-engine"),
            .product(name: "Sparkle", package: "Sparkle"),
        ],
        // bundle.py embeds Sparkle.framework in Today Notes.app/Contents/Frameworks.
        linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
    ))
}
let package = Package(
    name: "Today", platforms: [.macOS(.v14)], products: products,
    dependencies: coreOnly ? [] : [
        .package(path: "Vendor/swift-markdown-engine"),
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: targets
)
