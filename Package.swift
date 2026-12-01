// swift-tools-version:6.2
import PackageDescription
let settings: [SwiftSetting] = [.swiftLanguageMode(.v5)]
let package = Package(
  name: "Nurture",
  platforms: [.macOS("26.0")],
  targets: [
    .target(name: "SMC", swiftSettings: settings),
    .executableTarget(name: "Nurture", dependencies: ["SMC"], swiftSettings: settings),
    .executableTarget(name: "NurtureFan", dependencies: ["SMC"], swiftSettings: settings),
  ]
)
