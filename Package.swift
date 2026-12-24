// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-only OR LicenseRef-Tenon-Commercial
import PackageDescription

let package = Package(
    name: "tenon",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "AnchorCore"),
        .executableTarget(name: "Tenon", dependencies: ["AnchorCore"]),
        .executableTarget(name: "TenonCheck", dependencies: ["AnchorCore"]),
        .executableTarget(name: "AnchorProbe", dependencies: ["AnchorCore"]),
        .testTarget(name: "AnchorCoreTests", dependencies: ["AnchorCore"]),
        .testTarget(name: "TenonTests", dependencies: ["Tenon"]),
    ]
)
