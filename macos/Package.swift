// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "TalkZero",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "TalkZero", targets: ["TalkZero"])],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.6"), .package(name: "AppUpdates", path: "../shared/updates")],
    targets: [.executableTarget(name: "TalkZero", dependencies: [.product(name: "Sparkle", package: "Sparkle"), .product(name: "AppUpdates", package: "AppUpdates")])]
)
