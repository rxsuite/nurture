// swift-tools-version:6.2
import PackageDescription
let package = Package(
  name: "Yappi",
  platforms: [.macOS("26.0")],
  targets: [.executableTarget(name: "Yappi", swiftSettings: [.swiftLanguageMode(.v5)])]
)
