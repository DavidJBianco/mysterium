// swift-tools-version: 5.9
import Foundation
import PackageDescription

// npm pins the source archive. SwiftPM uses the installed package for both targets.
let source = ProcessInfo.processInfo.environment["ARTIFICIUM_SOURCE"]!
let desktop = Target.Dependency.product(name: "ArtificiumDesktop", package: "artificium-desktop")
let package = Package(
    name: "MysteriumDesktop",
    platforms: [.macOS("15.0")],
    dependencies: [.package(path: source)],
    targets: [
        .executableTarget(name: "MysteriumMenu", dependencies: [desktop]),
        .executableTarget(name: "MenuCheck", dependencies: [desktop], swiftSettings: [.define("MENU_CHECK")])
    ]
)
