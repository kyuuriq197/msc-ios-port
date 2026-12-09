// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MySummerCarLauncher",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "LauncherCore", targets: ["LauncherCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", from: "0.9.19")
    ],
    targets: [
        .target(
            name: "LauncherCore",
            dependencies: [
                .product(name: "ZIPFoundation", package: "zipfoundation")
            ]
        ),
        .testTarget(
            name: "LauncherCoreTests",
            dependencies: [
                "LauncherCore",
                .product(name: "ZIPFoundation", package: "zipfoundation")
            ],
            path: "tests/LauncherCoreTests"
        )
    ]
)
