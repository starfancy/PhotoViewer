// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "PhotoViewer",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "PhotoViewer",
            path: "Sources/PhotoViewer",
            swiftSettings: [
                // 先用 Swift 5 语言模式收敛并发检查，后续按模块逐步迁移到 Swift 6 严格模式
                .swiftLanguageMode(.v5),
                .define("DEBUG", .when(configuration: .debug))
            ]
        )
    ]
)
