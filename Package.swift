// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Harbor",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Harbor", targets: ["Harbor"]),
    ],
    dependencies: [
        .package(url: "https://github.com/getsentry/sentry-cocoa", exact: "9.26.0"),
    ],
    targets: [
        .executableTarget(
            name: "Harbor",
            dependencies: [
                .product(name: "Sentry", package: "sentry-cocoa"),
            ],
            path: "Sources/Harbor",
            exclude: [
                "Info.plist",
                "Matcher.swift",
                "Resources",
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
            ]
        ),
        .testTarget(
            name: "HarborTests",
            dependencies: ["Harbor"],
            path: "Tests/HarborTests"
        ),
    ],
)
