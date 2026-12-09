// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacWheels",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MacWheels", targets: ["MacWheels"])],
    targets: [
        .target(name: "MacWheelsCore"),
        .executableTarget(name: "MacWheels", dependencies: ["MacWheelsCore"]),
        .testTarget(name: "MacWheelsCoreTests", dependencies: ["MacWheelsCore"])
    ]
)
