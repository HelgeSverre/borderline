// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Borderline",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Borderline", targets: ["Borderline"])
    ],
    targets: [
        .executableTarget(
            name: "Borderline",
            path: "Sources/Borderline",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
