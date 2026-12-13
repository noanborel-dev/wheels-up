// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "WheelsUp",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FlightCore"),
        .executableTarget(name: "WheelsUp", dependencies: ["FlightCore"]),
        .testTarget(name: "FlightCoreTests", dependencies: ["FlightCore"]),
    ]
)
