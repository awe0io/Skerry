// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SkerryKit",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [.library(name: "SkerryKit", targets: ["SkerryKit"])],
    targets: [
        // 只用 Foundation，单元测试要能在 Linux 上跑。钥匙串、WebSocket 放在 App 里。
        .target(name: "SkerryKit"),
        .testTarget(name: "SkerryKitTests", dependencies: ["SkerryKit"]),
    ]
)
