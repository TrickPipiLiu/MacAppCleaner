// swift-tools-version: 5.10
import Foundation
import PackageDescription

let cltTestingPluginDir = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
let testSwiftSettings: [SwiftSetting] = FileManager.default.fileExists(atPath: cltTestingPluginDir)
    ? [.unsafeFlags(["-plugin-path", cltTestingPluginDir])]
    : []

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
        ),
        .testTarget(
            name: "MacAppCleanerTests",
            dependencies: ["MacAppCleaner"],
            path: "Tests/MacAppCleanerTests",
            swiftSettings: testSwiftSettings
        )
    ]
)
