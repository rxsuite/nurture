// swift-tools-version:6.2
import PackageDescription
let package = Package(
  name: "Nurture",
  platforms: [.macOS("26.0")],
  targets: [.executableTarget(name: "Nurture", swiftSettings: [.swiftLanguageMode(.v5)])]
)
