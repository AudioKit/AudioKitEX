// swift-tools-version:5.5
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "AudioKitEX",
    platforms: [.macOS(.v12), .iOS(.v13), .tvOS(.v13)],
    products: [.library(name: "AudioKitEX", targets: ["AudioKitEX"])],
    dependencies: [.package(url: "https://github.com/AudioKit/AudioKit", from: "5.7.1")],
    targets: [
        .target(name: "AudioKitEX", dependencies: ["AudioKit", "CAudioKitEX"]),
        .target(name: "CAudioKitEX", cxxSettings: [.headerSearchPath(".")]),
        .target(name: "CAudioKitEXTestSupport", dependencies: ["CAudioKitEX"], path: "Tests/CAudioKitEXTestSupport"),
        .testTarget(name: "AudioKitEXTests",
                    dependencies: ["AudioKitEX", "CAudioKitEXTestSupport"],
                    resources: [.copy("TestResources/")])
    ],
    cxxLanguageStandard: .cxx14
)

