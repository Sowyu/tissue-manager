// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TissueManager",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "TissueManager", targets: ["TissueManager"])],
    dependencies: [.package(path: "Vendor/SwiftTerm")],
    targets: [
        .target(name: "TissueTerminal", dependencies: ["SwiftTerm"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(
            name: "TissueManager",
            dependencies: ["TissueTerminal"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.unsafeFlags(["-F", "/System/Library/PrivateFrameworks"]), .linkedFramework("SkyLight")]
        ),
        .testTarget(name: "TissueManagerTests", dependencies: ["TissueManager", "TissueTerminal"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
