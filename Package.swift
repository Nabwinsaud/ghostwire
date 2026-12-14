// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Ghostwire",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.65.0"),
        .package(url: "https://github.com/apple/swift-nio-ssl.git", from: "2.27.0"),
        .package(url: "https://github.com/apple/swift-certificates.git", from: "1.5.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"5.0.0"),
    ],
    targets: [
        .target(name: "GhostwireCore", dependencies: [
            .product(name: "NIOCore", package: "swift-nio"),
            .product(name: "NIOPosix", package: "swift-nio"),
            .product(name: "NIOHTTP1", package: "swift-nio"),
            .product(name: "NIOConcurrencyHelpers", package: "swift-nio"),
            .product(name: "NIOSSL", package: "swift-nio-ssl"),
            .product(name: "X509", package: "swift-certificates"),
            .product(name: "Crypto", package: "swift-crypto"),
        ]),
        // Self-test: `swift run ghostwire-selftest`. (Command Line Tools' swift-testing runner finds no tests.)
        .executableTarget(name: "GhostwireApp", dependencies: ["GhostwireCore"]),
        .executableTarget(name: "ghostwire", dependencies: ["GhostwireCore"]),
        .executableTarget(name: "ghostwire-selftest", dependencies: ["GhostwireCore"]),
    ],
    swiftLanguageModes: [.v5]
)
