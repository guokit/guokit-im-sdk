// swift-tools-version:6.0
// 只为在 Mac 上 swift test 插件 iOS 端的 Swift 桥（模型 JSON 出口）。HBuilderX 不读它；插件包与发行包都不含 uniapp-x/。
import PackageDescription

let package = Package(
    name: "GuokitImUniappXTests",
    platforms: [.macOS(.v12)],
    dependencies: [.package(name: "GuokitIM", path: "..")],
    targets: [
        .target(
            name: "GuokitImBridge",
            dependencies: [.product(name: "GuokitIM", package: "GuokitIM")],
            path: "guokit-im/utssdk/app-ios",
            exclude: ["config.json", "index.uts", "Resources"],
            sources: ["ImJson.swift", "GuokitImBridge.swift"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "GuokitImBridgeTests",
            dependencies: ["GuokitImBridge", .product(name: "GuokitIM", package: "GuokitIM")],
            path: "tests/ios",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
