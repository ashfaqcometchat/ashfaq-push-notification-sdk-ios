// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CometChatPushNotifications",
    platforms: [
        // CometChatCallsSDK requires iOS 15.1.
        .iOS("15.1")
    ],
    products: [
        .library(
            name: "CometChatPushNotificationsSwift",
            targets: ["CometChatPushNotificationsSwift"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/cometchat/chat-sdk-ios.git", from: "4.1.3"),
        // Enables the full VoIP + CallKit experience. The Calls/* sources are guarded by
        // `#if canImport(CometChatCallsSDK)` and compile out if this dependency is removed.
        .package(url: "https://github.com/cometchat-pro/ios-calls-sdk.git", from: "5.0.0"),
    ],
    targets: [
        .target(
            name: "CometChatPushNotificationsSwift",
            dependencies: [
                .product(name: "CometChatSDK", package: "chat-sdk-ios"),
                .product(name: "CometChatCallsSDK", package: "ios-calls-sdk"),
            ],
            path: "CometChatPushNotifications",
            exclude: ["CometChatPNkit.docc"]
        ),
    ]
)
