// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RapidSTORM",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "rapidSTORM", targets: ["RapidSTORM"])],
    targets: [
        .executableTarget(
            name: "RapidSTORM",
            path: "Sources/RapidSTORM",
            swiftSettings: [.unsafeFlags(["-parse-as-library"])]
        )
    ],
    swiftLanguageVersions: [.v5]
)
