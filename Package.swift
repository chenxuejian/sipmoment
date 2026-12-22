// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SipMoment",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "SipMoment", targets: ["SipMoment"]),
        .library(name: "SipMomentKit", targets: ["SipMomentKit"])
    ],
    targets: [
        .target(
            name: "SipMomentKit",
            path: "Sources/SipMomentKit",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "SipMoment",
            dependencies: ["SipMomentKit"],
            path: "Sources/SipMoment"
        ),
        .executableTarget(
            name: "SipMomentTests",
            dependencies: ["SipMomentKit"],
            path: "Tests/SipMomentTests"
        )
    ],
    swiftLanguageVersions: [.v5]
)
