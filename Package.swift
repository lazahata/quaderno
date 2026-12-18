// swift-tools-version: 6.0
import Foundation
import PackageDescription

let packageDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let infoPlistPath = packageDir.appendingPathComponent("Resources/Info.plist").path

let package = Package(
    name: "QuadernoManager",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "QuadernoKit",
            targets: ["QuadernoKit"]
        ),
        .executable(
            name: "QuadernoManager",
            targets: ["QuadernoApp"]
        ),
    ],
    targets: [
        .target(
            name: "QuadernoKit",
            path: "Sources/QuadernoKit"
        ),
        .executableTarget(
            name: "QuadernoApp",
            dependencies: ["QuadernoKit"],
            path: "Sources/QuadernoApp",
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", infoPlistPath,
                ])
            ]
        ),
        .testTarget(
            name: "QuadernoKitTests",
            dependencies: ["QuadernoKit"],
            path: "Tests/QuadernoKitTests"
        ),
    ]
)
