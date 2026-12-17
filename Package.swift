// swift-tools-version: 5.9
import PackageDescription
import Foundation

// 默认一律构建公开 / 开源版（不包含脱壳功能与内嵌二进制）。
// 仅在同时满足以下全部条件时才启用本地开发者内部测试脱壳模块：
//   1. 显式传入环境变量 MA_DEV_DECRYPT=1（且未设置 MA_PUBLIC_BUILD=1）
//   2. 本机存在被 .gitignore 忽略的 DevDecrypt 目录（开源仓库中不存在）
let fm = FileManager.default
let devDecryptPresent =
    fm.fileExists(atPath: "Sources/MacAssistantKit/DevDecrypt") &&
    fm.fileExists(atPath: "Sources/MacAssistant/Views/DevDecrypt")
let enableDevAppDecrypt =
    ProcessInfo.processInfo.environment["MA_DEV_DECRYPT"] == "1" &&
    ProcessInfo.processInfo.environment["MA_PUBLIC_BUILD"] != "1" &&
    devDecryptPresent

var kitResources: [Resource] = [
    .process("Localization"),
    .copy("Resources/libsubstrate.dylib"),
    .copy("Resources/CloneSupport"),
    .copy("Resources/CuteIcons"),
    .copy("Resources/FolderCostumes"),
    .copy("Resources/AIIcons")
]
var kitExcludes: [String] = []
var appExcludes: [String] = []
var devDecryptSwiftSettings: [SwiftSetting] = []

if enableDevAppDecrypt {
    devDecryptSwiftSettings.append(.define("DEV_APP_DECRYPT"))
    if fm.fileExists(atPath: "Sources/MacAssistantKit/Resources/unfairplay") {
        kitResources.append(.copy("Resources/unfairplay"))
    }
    if fm.fileExists(atPath: "Sources/MacAssistantKit/Resources/ipatool") {
        kitResources.append(.copy("Resources/ipatool"))
    }
} else {
    for rel in ["DevDecrypt", "Resources/unfairplay", "Resources/ipatool"] {
        if fm.fileExists(atPath: "Sources/MacAssistantKit/\(rel)") {
            kitExcludes.append(rel)
        }
    }
    if fm.fileExists(atPath: "Sources/MacAssistant/Views/DevDecrypt") {
        appExcludes.append("Views/DevDecrypt")
    }
}

var targets: [Target] = [
    .target(
        name: "AssetCatalogSupport",
        path: "Sources/AssetCatalogSupport",
        publicHeadersPath: "include"
    ),
    .target(
        name: "MacAssistantKit",
        dependencies: ["AssetCatalogSupport"],
        path: "Sources/MacAssistantKit",
        exclude: kitExcludes,
        resources: kitResources,
        swiftSettings: devDecryptSwiftSettings,
        linkerSettings: [
            .linkedFramework("IOKit"),
            .linkedFramework("AppKit"),
            .linkedFramework("Security")
        ]
    ),
    .executableTarget(
        name: "MacAssistant",
        dependencies: ["MacAssistantKit"],
        path: "Sources/MacAssistant",
        exclude: appExcludes,
        // AppIcon.png 必须保持 copy：build_app.sh 会校验它与 canonical PNG 的哈希一致。
        // 语言资源单独放在 Localization/ 下，避免与 copy 规则争夺同一路径。
        resources: [
            .copy("Resources/AppIcon.png"),
            .copy("Resources/AppIcons"),
            .process("Localization")
        ],
        swiftSettings: devDecryptSwiftSettings,
        linkerSettings: [
            .linkedFramework("CoreWLAN"),
            .linkedFramework("CoreAudio"),
            .linkedFramework("IOBluetooth"),
            .linkedFramework("IOKit"),
            .linkedFramework("Network"),
            .linkedFramework("SystemConfiguration"),
            .linkedFramework("ApplicationServices")
        ]
    ),
    // 只跑 pmset 与电池 SMC 控制白名单的小程序。菜单栏进程不把自己提权，避免整份 SwiftUI 应用以 root 启动。
    .executableTarget(
        name: "MacAssistantEnergyHelper",
        path: "Sources/MacAssistantEnergyHelper",
        linkerSettings: [
            .linkedFramework("IOKit")
        ]
    )
]

// Tests/ 不在公开树里时跳过，避免 clone 后因缺路径导致 `swift build` 失败。
if fm.fileExists(atPath: "Tests/MacAssistantKitTests") {
    targets.append(
        .testTarget(
            name: "MacAssistantKitTests",
            dependencies: ["MacAssistantKit", "MacAssistantEnergyHelper"],
            path: "Tests/MacAssistantKitTests",
            swiftSettings: devDecryptSwiftSettings
        )
    )
}

let package = Package(
    name: "MacAssistant",
    // 开发语言：任何语言缺词条时回退到简体中文。
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "MacAssistant", targets: ["MacAssistant"]),
        .executable(name: "MacAssistantEnergyHelper", targets: ["MacAssistantEnergyHelper"]),
        .library(name: "MacAssistantKit", targets: ["MacAssistantKit"])
    ],
    targets: targets
)
