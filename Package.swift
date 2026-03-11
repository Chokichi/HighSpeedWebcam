// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "HighSpeedWebCam",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .target(
            name: "IOKitUVC",
            path: "Sources/IOKitUVC",
            sources: ["IOKitUVC.c"],
            publicHeadersPath: "include",
            cSettings: [.headerSearchPath("include")],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation")
            ]
        ),
        .executableTarget(
            name: "HighSpeedWebCam",
            dependencies: ["IOKitUVC"]
        ),
    ]
)
