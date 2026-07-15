//
//  CometChatPNKitDelegate.swift
//  CometChatPushNotifications
//

import Foundation
import CometChatSDK

#if canImport(CometChatCallsSDK)
import CometChatCallsSDK
#endif

/// The push-token platform a registration event refers to.
public enum CometChatPushTokenPlatform: String {
    /// APNs device token (chat notifications).
    case apns
    /// FCM token.
    case fcm
    /// PushKit VoIP token (incoming calls).
    case voip
}

#if canImport(CometChatCallsSDK)
/// Why an incoming call was missed.
public enum CometChatMissedCallReason {
    /// The call rang but was never answered before it timed out.
    case unanswered
    /// The caller cancelled the call before it was answered.
    case cancelled
}
#endif

/// Delegate protocol for CometChatPushNotifications navigation and call events.
/// The host app implements this to handle navigation when notifications are tapped
/// and to present/cleanup the call screen.
///
/// All methods have default (no-op) implementations so you only override what you need.
public protocol CometChatPushNotificationsDelegate: AnyObject {

    // MARK: - Navigation (Notification Taps)

    /// Called when the user taps a notification for a one-on-one chat.
    func navigateToChat(for user: User)

    /// Called when the user taps a notification for a group chat.
    func navigateToChat(for group: Group)

    /// Called when the notification payload type is unrecognized.
    func navigateToDefaultScreen()

    /// Called when the user taps a campaign / engagement notification sent from the
    /// CometChat dashboard. PNkit has already marked the push as clicked on the server.
    /// Navigate to your in-app notifications feed here. Defaults to `navigateToDefaultScreen()`.
    func navigateToNotificationsFeed()

    // MARK: - Token Registration Events (observability)

    /// Called whenever a push token is successfully registered with the CometChat
    /// server — including automatic registrations (VoIP token capture, re-registration
    /// after login). Useful for logging/analytics. Optional.
    func onPushTokenRegistered(platform: CometChatPushTokenPlatform)

    /// Called whenever a push token registration fails — including automatic
    /// registrations that have no closure to report through. Surface or log this
    /// to catch misconfigured provider IDs early. Optional.
    func onPushTokenRegistrationFailed(platform: CometChatPushTokenPlatform, error: CometChatException)

    #if canImport(CometChatCallsSDK)
    // MARK: - Call Lifecycle

    /// Called when the user answers an incoming VoIP call (via CallKit or foreground UI).
    ///
    /// **IMPORTANT:** The call has ALREADY been accepted on the CometChat server at this point.
    /// Do NOT call `CometChat.acceptCall()` again — it will fail with "Call is in progress".
    ///
    /// Your implementation should:
    /// 1. Present your call UI (e.g., `CometChatOngoingCall` or a custom view)
    /// 2. Generate a call token and start the WebRTC session for `sessionId`.
    func presentCallScreen(for call: Call, sessionId: String)

    /// Called after PNkit has fully cleaned up a call (WebRTC ended, CallKit cleared, state reset).
    /// Use this to dismiss your call UI, deactivate audio session, and re-init the Calls SDK if needed.
    func onCallCleanupComplete()

    // MARK: - Outgoing Call Events (forwarded from CometChatCallDelegate)

    /// Called when the remote user accepts your outgoing call.
    func onOutgoingCallAccepted(call: Call)

    /// Called when the remote user rejects your outgoing call.
    func onOutgoingCallRejected(call: Call)

    /// Called when an incoming call is cancelled by the caller before you answered.
    func onIncomingCallCancelled(call: Call)

    /// Called when an incoming call is missed (rang unanswered or was cancelled by
    /// the caller). PNkit has already posted the missed-call notification; use this
    /// to update your own UI (e.g. a missed-call badge or call log). Optional.
    func onCallMissed(call: Call, reason: CometChatMissedCallReason)

    /// Called when the call's mute state changes via the native CallKit screen.
    /// The Calls SDK audio has ALREADY been muted/unmuted — use this to update the
    /// mute button in your own call UI. Optional.
    func onCallMuteStateChanged(isMuted: Bool)
    #endif
}

// MARK: - Default Implementations (all optional)

public extension CometChatPushNotificationsDelegate {
    func navigateToChat(for user: User) {}
    func navigateToChat(for group: Group) {}
    func navigateToDefaultScreen() {}
    func navigateToNotificationsFeed() { navigateToDefaultScreen() }
    func onPushTokenRegistered(platform: CometChatPushTokenPlatform) {}
    func onPushTokenRegistrationFailed(platform: CometChatPushTokenPlatform, error: CometChatException) {}

    #if canImport(CometChatCallsSDK)
    func onCallCleanupComplete() {}
    func onOutgoingCallAccepted(call: Call) {}
    func onOutgoingCallRejected(call: Call) {}
    func onIncomingCallCancelled(call: Call) {}
    func onCallMissed(call: Call, reason: CometChatMissedCallReason) {}
    func onCallMuteStateChanged(isMuted: Bool) {}
    #endif
}
