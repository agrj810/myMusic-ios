// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CodaCore",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS("16.0")],
    products: [
        .library(name: "CodaCore", targets: ["CodaCore"]),
    ],
    targets: [
        .target(
            name: "CodaCore",
            path: "Sources/CodaCore",
            exclude: ["Resources"],
            resources: [
                .copy("Features/Home/QishuiModeIcons"),
                .copy("Core/API/QishuiVerificationAssets")
            ]
        )
    ]
)
