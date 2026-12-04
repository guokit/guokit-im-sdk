// swift-tools-version:6.0
// guokit IM iOS 原生客户端 SDK。源码在 ios/，见 ios/README.md。
// 放在仓库根目录是 SPM 的要求（只认根目录的清单）；Packagist 的发行包经 .gitattributes 排除了它。
import PackageDescription

let package = Package(
    name: "GuokitIM",
    // macOS 只为在 Mac 上直接 swift test，对外只承诺 iOS。
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "GuokitIM", targets: ["GuokitIM"]),
    ],
    dependencies: [
        .package(url: "https://github.com/centrifugal/centrifuge-swift", .upToNextMinor(from: "0.11.0")),
    ],
    targets: [
        .target(
            name: "GuokitIM",
            dependencies: [.product(name: "SwiftCentrifuge", package: "centrifuge-swift")],
            path: "ios/Sources/GuokitIM",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "GuokitIMTests",
            dependencies: ["GuokitIM"],
            path: "ios/Tests/GuokitIMTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
