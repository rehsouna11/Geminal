// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Geminal",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.2.0")
    ],
    targets: [
        .executableTarget(name: "Geminal", dependencies: ["SwiftTerm"])
    ]
)
