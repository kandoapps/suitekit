// swift-tools-version: 6.0
import PackageDescription

// SuiteKit - общая библиотека для всех приложений набора:
// настройки, которые позже будет редактировать хаб, и сообщения между приложениями.
let package = Package(
    name: "SuiteKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SuiteKit", targets: ["SuiteKit"]),
    ],
    targets: [
        .target(name: "SuiteKit"),
        .testTarget(name: "SuiteKitTests", dependencies: ["SuiteKit"]),
    ]
)
