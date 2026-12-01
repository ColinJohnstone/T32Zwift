// swift-tools-version:5.9
//
// T3 Garmin Bridge — macOS companion package.
//
// Targets share this directory as their root so the repository keeps the
// folder layout from the project specification (FTMS/, Models/, Views/ ...).
//
//   T3Core              Platform-independent: models, FTMS decoder, metrics
//                       engine, connection state machine, simulator,
//                       diagnostics export. Builds and tests on Linux.
//   T3BluetoothMac      CoreBluetooth adapter (macOS only).
//   T3GarminBridge      SwiftUI application (macOS only).
//   T3CoreTests         XCTest suite for T3Core (Linux + macOS).
//
import PackageDescription

let coreSources = ["Models", "FTMS", "Protocols", "Services", "Diagnostics"]
let allTopLevel = ["App", "Bluetooth", "Views", "Tests", "Resources", "Scripts",
                   "Models", "FTMS", "Protocols", "Services", "Diagnostics", "README.md"]

func excluding(_ keep: [String]) -> [String] { allTopLevel.filter { !keep.contains($0) } }

var targets: [Target] = [
    .target(
        name: "T3Core",
        path: ".",
        exclude: excluding(coreSources),
        sources: coreSources
    ),
    .testTarget(
        name: "T3CoreTests",
        dependencies: ["T3Core"],
        path: "Tests/T3CoreTests"
    ),
]

var products: [Product] = [
    .library(name: "T3Core", targets: ["T3Core"]),
]

#if os(macOS)
targets += [
    .target(
        name: "T3BluetoothMac",
        dependencies: ["T3Core"],
        path: ".",
        exclude: excluding(["Bluetooth"]),
        sources: ["Bluetooth"]
    ),
    .executableTarget(
        name: "T3GarminBridge",
        dependencies: ["T3Core", "T3BluetoothMac"],
        path: ".",
        exclude: excluding(["App", "Views"]),
        sources: ["App", "Views"]
    ),
]
products.append(.executable(name: "T3GarminBridge", targets: ["T3GarminBridge"]))
#endif

let package = Package(
    name: "T3GarminBridge",
    platforms: [.macOS(.v13)],
    products: products,
    targets: targets,
    swiftLanguageVersions: [.v5]
)
