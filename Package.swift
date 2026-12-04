// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MacAppCleaner",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "MacAppCleaner",
            targets: ["MacAppCleaner"]
        )
    ],
    targets: [
        .executableTarget(
            name: "MacAppCleaner",
            path: "Sources/MacAppCleaner",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Security"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        )
    ]
)
