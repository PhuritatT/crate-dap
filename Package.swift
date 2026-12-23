// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Crate",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "Crate", targets: ["Crate"])],
    targets: [
        .executableTarget(
            name: "Crate", path: "Sources/Crate",
            swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]
        )
    ],
    swiftLanguageModes: [.v5]
)
