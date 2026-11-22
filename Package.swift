// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "GoodBar", platforms: [.macOS(.v13)], products: [
    .executable(name: "GoodBar", targets: ["GoodBar"]),
    .executable(name: "GoodBarSensors", targets: ["GoodBarSensors"]),
    .executable(name: "GoodBarFanHelper", targets: ["GoodBarFanHelper"])
], targets: [
    .target(name: "SystemMonitoring"),
    .target(name: "FanControlCore"),
    .target(name: "FanHardware", dependencies: ["FanControlCore", "SystemMonitoring"]),
    .executableTarget(name: "GoodBar", dependencies: ["SystemMonitoring", "FanControlCore", "FanHardware"], path: "Sources/TouchBarLearning"),
    .executableTarget(name: "GoodBarSensors", dependencies: ["SystemMonitoring"], path: "Sources/GoodBarSensors"),
    .executableTarget(name: "GoodBarFanHelper", dependencies: ["FanControlCore", "FanHardware", "SystemMonitoring"], path: "Sources/GoodBarFanHelper")
])
