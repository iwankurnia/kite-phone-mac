// swift-tools-version: 6.0
// KiteOS Phone for macOS. Built with the Command Line Tools alone (no Xcode): `./build.sh` makes the .app.
//
// Targets (each part builds on KitePhoneCore only; the app target composes them):
//   KitePhoneCore    the seams: Contracts, Models, Paths, PhoneKeymap (integrator only)
//   KitePhoneAgent   the agent: adb, pairing, phones, sessions, sound, extras, library, socket + CLI
//   KitePhoneStream  our own scrcpy client: scrcpy-server protocol, VideoToolbox, the app frame windows
//   KitePhoneMac     Mac integration: menu-bar icon + flyout, notifications, clipboard, power, login item
//   KitePhoneUI      the Phone window (Phone Link layout, pairing, Apps/Photos/Files/Manage, settings)
//   KitePhone        the app: composition root (main.swift)
//   KitePhoneWindow  one phone app's window as an app of its own (its own Dock icon), driven by the app over its
//                    socket; KitePhone.app/Contents/Helpers/KitePhoneWindow, hard-linked into each window app
import PackageDescription

let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "KitePhone",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "KitePhone", targets: ["KitePhone"]),
        .executable(name: "KitePhoneWindow", targets: ["KitePhoneWindow"]),
    ],
    targets: [
        .target(name: "KitePhoneCore", swiftSettings: v5),
        .target(name: "KitePhoneAgent", dependencies: ["KitePhoneCore"], swiftSettings: v5),
        .target(name: "KitePhoneStream", dependencies: ["KitePhoneCore"], swiftSettings: v5),
        .target(name: "KitePhoneMac", dependencies: ["KitePhoneCore"], swiftSettings: v5),
        .target(name: "KitePhoneUI", dependencies: ["KitePhoneCore"], swiftSettings: v5),
        .executableTarget(name: "KitePhone",
                          dependencies: ["KitePhoneCore", "KitePhoneAgent", "KitePhoneStream", "KitePhoneMac", "KitePhoneUI"],
                          swiftSettings: v5),
        .executableTarget(name: "KitePhoneWindow", dependencies: ["KitePhoneCore", "KitePhoneStream"],
                          swiftSettings: v5),
        // Demos: each part runs on its own with fakes (swift run <Part>Demo), no phone needed.
        .executableTarget(name: "UIDemo", dependencies: ["KitePhoneUI", "KitePhoneCore"], path: "Demos/UIDemo",
                          swiftSettings: v5),
        .executableTarget(name: "MacDemo", dependencies: ["KitePhoneMac", "KitePhoneCore"], path: "Demos/MacDemo",
                          swiftSettings: v5),
        .executableTarget(name: "StreamDemo", dependencies: ["KitePhoneStream", "KitePhoneCore"],
                          path: "Demos/StreamDemo", swiftSettings: v5),
        .testTarget(name: "KitePhoneAgentTests", dependencies: ["KitePhoneAgent", "KitePhoneCore"],
                    path: "Tests/KitePhoneAgentTests", resources: [.copy("Fixtures")], swiftSettings: v5),
        .testTarget(name: "KitePhoneStreamTests", dependencies: ["KitePhoneStream", "KitePhoneCore"],
                    path: "Tests/KitePhoneStreamTests", swiftSettings: v5),
        .testTarget(name: "KitePhoneMacTests", dependencies: ["KitePhoneMac", "KitePhoneCore"],
                    path: "Tests/KitePhoneMacTests", swiftSettings: v5),
    ]
)
