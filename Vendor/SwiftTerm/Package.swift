// swift-tools-version: 6.2
import PackageDescription

// SwiftTerm 1.99.6 (MIT, https://github.com/migueldeicaza/SwiftTerm), Mac sources only. Upstream's manifest also
// fetches packages for its Linux and web builds, which a Mac build never uses.
let package = Package(
    name: "SwiftTerm",
    platforms: [.macOS(.v26)],
    products: [.library(name: "SwiftTerm", targets: ["SwiftTerm"])],
    targets: [.target(name: "SwiftTerm", swiftSettings: [.swiftLanguageMode(.v5)])]
)
