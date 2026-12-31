// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "BandToMIDI",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "BandKit"),
        .executableTarget(name: "BandToMIDI", dependencies: ["BandKit"]),
        .testTarget(name: "BandKitTests", dependencies: ["BandKit"]),
    ]
)
