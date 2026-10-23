// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GiaeCalendarKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "GiaeCalendarKit", targets: ["GiaeCalendarKit"]),
    ],
    targets: [
        .target(
            name: "GiaeCalendarKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "GiaeCalendarKitTests",
            dependencies: ["GiaeCalendarKit"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
