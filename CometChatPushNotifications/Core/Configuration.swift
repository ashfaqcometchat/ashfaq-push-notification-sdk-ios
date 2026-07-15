//
//  CometChatPNKitConfig.swift
//  CometChatPushNotifications
//

import Foundation
import UserNotifications
#if canImport(CometChatCallsSDK)
import UIKit
#endif

/// The parsed fields from a CometChat push notification payload.
/// Passed to the `notificationContentModifier` so the host app can customize what's displayed.
public struct CometChatNotificationInfo {
    /// "chat" or "call"
    public let type: String?
    /// "user" or "group"
    public let receiverType: String?
    /// Sender's UID
    public let senderUid: String?
    /// Sender's display name
    public let senderName: String?
    /// Sender's avatar URL
    public let senderAvatar: String?
    /// Receiver ID (group GUID for group messages)
    public let receiverId: String?
    /// Receiver name (group name for group messages)
    public let receiverName: String?
    /// Message body text
    public let body: String?
    /// The raw payload dictionary for anything else the host app needs
    public let rawPayload: [AnyHashable: Any]
}

/// Configuration for CometChatPushNotifications initialization.
public struct CometChatPushNotificationsConfig {
    /// CometChat push provider ID from the dashboard.
    public let providerId: String
    /// Asset catalog image name for CallKit UI.
    public let callkitIconName: String?
    /// Sound file name for CallKit ringtone.
    public let callkitRingtoneName: String?
    /// Whether to automatically update the app badge count from push payloads. Defaults to `true`.
    public let enableBadgeCount: Bool

    /// App Group identifier shared between the app and its Notification Service Extension
    /// (e.g. `"group.com.yourcompany.yourapp"`). When set, PNkit forwards it to the CometChat SDK
    /// so delivery receipts sent from the extension and the app are de-duplicated.
    /// Use the same value in your `CometChatNotificationServiceExtension` subclass.
    public let extensionGroupID: String?

    /// Whether to show chat notifications while the app is in the foreground.
    /// Defaults to `true`. When `false`, chat notifications are suppressed in the foreground
    /// (the app is active, so the user is presumably already in the app).
    public let showInAppNotifications: Bool

    /// Optional closure to customize notification content before it's presented in the foreground.
    /// Return the modified `UNMutableNotificationContent`. If nil, the original content is used as-is.
    public let notificationContentModifier: ((UNMutableNotificationContent, CometChatNotificationInfo) -> UNMutableNotificationContent)?

    #if canImport(CometChatCallsSDK)
    /// How an incoming call is presented while the app is in the FOREGROUND.
    /// (Background/killed calls always ring through native CallKit.)
    public enum ForegroundCallPresentation {
        /// Report to CallKit — the native iOS call banner/screen. Default.
        case callKit
        /// Show the SDK's in-app incoming call view (`CometChatIncomingCallView`).
        case inApp
        /// Do nothing — the host app (or a UI Kit incoming-call screen) handles it.
        case none
    }

    /// Presentation used for incoming calls while the app is active.
    /// Defaults to `.callKit` (the native iOS call UI, same as background calls).
    public let foregroundCallPresentation: ForegroundCallPresentation

    /// Custom styling for the incoming call view (used when `foregroundCallPresentation == .inApp`).
    public let incomingCallStyle: CometChatIncomingCallStyle?

    public init(
        providerId: String,
        callkitIconName: String? = nil,
        callkitRingtoneName: String? = nil,
        enableBadgeCount: Bool = true,
        showInAppNotifications: Bool = true,
        extensionGroupID: String? = nil,
        foregroundCallPresentation: ForegroundCallPresentation = .callKit,
        incomingCallStyle: CometChatIncomingCallStyle? = nil,
        notificationContentModifier: ((UNMutableNotificationContent, CometChatNotificationInfo) -> UNMutableNotificationContent)? = nil
    ) {
        self.providerId = providerId
        self.callkitIconName = callkitIconName
        self.callkitRingtoneName = callkitRingtoneName
        self.enableBadgeCount = enableBadgeCount
        self.showInAppNotifications = showInAppNotifications
        self.extensionGroupID = extensionGroupID
        self.foregroundCallPresentation = foregroundCallPresentation
        self.incomingCallStyle = incomingCallStyle
        self.notificationContentModifier = notificationContentModifier
    }
    #else
    public init(
        providerId: String,
        callkitIconName: String? = nil,
        callkitRingtoneName: String? = nil,
        enableBadgeCount: Bool = true,
        showInAppNotifications: Bool = true,
        extensionGroupID: String? = nil,
        notificationContentModifier: ((UNMutableNotificationContent, CometChatNotificationInfo) -> UNMutableNotificationContent)? = nil
    ) {
        self.providerId = providerId
        self.callkitIconName = callkitIconName
        self.callkitRingtoneName = callkitRingtoneName
        self.enableBadgeCount = enableBadgeCount
        self.showInAppNotifications = showInAppNotifications
        self.extensionGroupID = extensionGroupID
        self.notificationContentModifier = notificationContentModifier
    }
    #endif
}
