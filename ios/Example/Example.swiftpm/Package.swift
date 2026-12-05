// swift-tools-version: 5.9
// guokit IM iOS SDK 示例 App（Xcode 的 App 包格式，双击 Example.swiftpm 即可打开）。
// 只为演示与本机联调，不是 SDK 的一部分，根目录 Package.swift 的产品里没有它。
import PackageDescription
import AppleProductTypes

let package = Package(
    name: "GuokitIMExample",
    platforms: [.iOS("15.0")],
    products: [
        .iOSApplication(
            name: "GuokitIMExample",
            targets: ["App"],
            bundleIdentifier: "dev.guokit.im.example",
            displayVersion: "1.0",
            bundleVersion: "1",
            appIcon: .placeholder(icon: .chatMessage),
            accentColor: .presetColor(.blue),
            supportedDeviceFamilies: [.phone, .pad],
            supportedInterfaceOrientations: [.portrait, .landscapeRight, .landscapeLeft, .portraitUpsideDown(.when(deviceFamilies: [.pad]))],
            additionalInfoPlistContentFilePath: "AdditionalInfo.plist"
        ),
    ],
    dependencies: [
        // 本地依赖仓库根目录的 SDK；接入方用 .package(url: "https://github.com/guokit/guokit-im-sdk", from: "0.25.2")。
        // 显式起名：本地依赖的包标识默认取目录名（克隆下来可能叫 im-sdk 或 guokit-im-sdk），起名后与目录名无关。
        .package(name: "GuokitIM", path: "../../.."),
    ],
    targets: [
        .executableTarget(
            name: "App",
            dependencies: [.product(name: "GuokitIM", package: "GuokitIM")],
            path: "Sources"
        ),
    ]
)
