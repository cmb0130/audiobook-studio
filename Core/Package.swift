// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AudiobookStudioCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v12),
    ],
    products: [
        .library(name: "AudiobookStudioCore", targets: ["AudiobookStudioCore"]),
    ],
    targets: [
        .target(
            name: "ZipC",
            path: "Sources/ZipC",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedLibrary("z"),
            ]
        ),
        .target(
            name: "AudiobookStudioCore",
            dependencies: ["ZipC"],
            path: "Sources/AudiobookStudioCore"
        ),
        .testTarget(
            name: "AudiobookStudioCoreTests",
            dependencies: ["AudiobookStudioCore"],
            path: "Tests/AudiobookStudioCoreTests",
            resources: [
                .copy("Fixtures"),
            ]
        ),
    ]
)
