// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "HowmCore", platforms: [.iOS("27.0"), .macOS(.v14)],
  products: [.library(name: "HowmCore", targets: ["HowmCore"])],
  targets: [
    .target(name: "HowmCore"), .testTarget(name: "HowmCoreTests", dependencies: ["HowmCore"]),
  ])
