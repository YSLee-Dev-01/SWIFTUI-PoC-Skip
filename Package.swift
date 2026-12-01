// swift-tools-version: 6.1
// This is a Skip (https://skip.dev) package.
import PackageDescription

let package = Package(
    name: "SWIFTUI-PoC-Skip",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "SwiftUIPoCSkip", type: .dynamic, targets: ["SwiftUIPoCSkip"]),
    ],
    dependencies: [
        .package(url: "https://github.com/skiptools/skip.git", from: "1.9.21"),
        .package(url: "https://github.com/skiptools/skip-ui.git", from: "1.0.0"),
        .package(url: "https://github.com/navermaps/SPM-NMapsMap", exact: "3.24.1"),
        // D1: 로컬 DB(SQLite) 양 플랫폼 래퍼. 0.x라 마이너 업데이트에서 API가 바뀔 수 있어 고정한다
        .package(url: "https://github.com/skiptools/skip-sql.git", exact: "0.16.1")
    ],
    targets: [
        .target(name: "SwiftUIPoCSkip", dependencies: [
            .product(name: "SkipUI", package: "skip-ui"),
            .product(name: "SkipSQL", package: "skip-sql"),
            .product(name: "NMapsMap", package: "SPM-NMapsMap", condition: .when(platforms: [.iOS]))
        ], resources: [.process("Resources")], plugins: [.plugin(name: "skipstone", package: "skip")]),
        .testTarget(name: "SwiftUIPoCSkipTests", dependencies: [
            "SwiftUIPoCSkip",
            .product(name: "SkipTest", package: "skip")
        ], resources: [.process("Resources")], plugins: [.plugin(name: "skipstone", package: "skip")]),
    ]
)
