//
//  CometChatPNkit.swift
//  CometChatPushNotifications
//
//  Created by Aditya on 13/04/26.
//

import Foundation
import UIKit
import CometChatSDK
import UserNotifications
import AVFAudio

#if canImport(CometChatCallsSDK)
import PushKit
import CallKit
import CometChatCallsSDK
#endif

/// The main entry point for CometChatPushNotifications.
/// A singleton that manages push notification registration, foreground suppression,
/// notification tap handling, and (optionally) VoIP/CallKit integration.
public final class CometChatPushNotifications: NSObject {

    // MARK: - Singleton

    /// Shared singleton instance.
    public static let shared = CometChatPushNotifications()

    // MARK: - Public Properties

    /// Delegate for navigation and call-screen events. Held weakly to avoid retain cycles.
    public weak var delegate: CometChatPushNotificationsDelegate?

    // MARK: - Private State

    /// Stored configuration after `initialize` is called.
    var config: CometChatPushNotificationsConfig?

    /// Guard flag — methods that require initialization check this before proceeding.
    var isInitialized: Bool = false

    /// The ID of the currently active (on-screen) conversation, used for foreground suppression.
    private var activeConversationId: String?

    /// The type ("user" or "group") of the currently active conversation.
    private var activeConversationType: String?

    // MARK: - Call Readiness & Cleanup State

    #if canImport(CometChatCallsSDK)
    /// Whether the CometChatCalls SDK has been initialized and is ready.
    /// The host app calls `notifyCallsSDKReady()` once this is true.
    private var isCallsSDKReady: Bool = false

    /// Buffered action to execute once the Calls SDK is ready (cold-start scenario).
    private var pendingCallPresentation: (() -> Void)?

    /// Guard flag to prevent re-entrant cleanup during call teardown.
    var isCleaningUp: Bool = false
    #endif

    // MARK: - VoIP / CallKit State

    #if canImport(CometChatCallsSDK)
    /// PushKit registry for VoIP token delivery.
    var voipRegistry: PKPushRegistry?

    /// CallKit provider instance for reporting calls.
    var provider: CXProvider?

    /// CallKit call controller for requesting transactions.
    var callController = CXCallController()

    /// UUID of the currently active CallKit call.
    var activeCallUUID: UUID?

    /// CometChat Call object for the currently active call.
    var activeCall: Call?

    /// Guard flag to prevent calling CometChatCalls.endSession() multiple times per call.
    /// Calling endSession() twice corrupts the SDK and causes "not initialised" errors on next call.
    var hasEndedCurrentSession: Bool = false

    /// The in-app incoming call view currently on screen (foreground flow), if any.
    /// Tracked so it can be dismissed when the caller cancels or the call times out.
    var foregroundIncomingCallView: CometChatIncomingCallView?

    /// Current mute state of the active call, kept in sync between the native
    /// CallKit screen and the Calls SDK (see `setCallMuted(_:)`).
    var currentCallMuteState: Bool = false
    #endif // canImport(CometChatCallsSDK)

    // MARK: - Init

    private override init() {
        super.init()
    }

    // MARK: - Public Methods

    /// Initializes CometChatPushNotifications with the given configuration.
    ///
    /// This stores the config, optionally requests push permissions, registers notification
    /// categories, sets up `UNUserNotificationCenter.delegate`, and starts login lifecycle listeners.
    ///
    /// - Parameter config: The configuration containing provider ID and optional CallKit settings.
    public func initialize(config: CometChatPushNotificationsConfig) {
        self.config = config
        self.isInitialized = true

        // Register a notification category with a text-input reply action.
        let replyAction = UNTextInputNotificationAction(
            identifier: "REPLY_ACTION",
            title: "Reply",
            options: []
        )
        let messageCategory = UNNotificationCategory(
            identifier: "MessageCategory",
            actions: [replyAction],
            intentIdentifiers: [],
            options: []
        )
        UNUserNotificationCenter.current().setNotificationCategories([messageCategory])

        // PNkit always handles foreground notifications and taps.
        UNUserNotificationCenter.current().delegate = self

        // PNkit always requests push permissions and registers for remote notifications.
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            if granted {
                DispatchQueue.main.async {
                    UIApplication.shared.registerForRemoteNotifications()
                }
            }
            print("CometChatPushNotifications: Push permission \(granted ? "granted" : "denied")")
        }

        // Share delivery-receipt state with the Notification Service Extension via the App Group.
        if let groupID = config.extensionGroupID {
            CometChat.setExtensionGroupID(id: groupID)
        }

        CometChat.addLoginListener("pnkit-login-listener", self)

        #if canImport(CometChatCallsSDK)
        CometChat.calldelegate = self
        // Listen for in-call events (end/mute) so the native CallKit screen stays
        // in sync with the Calls SDK session.
        CometChatCalls.addCallEventListener(observerId: "pnkit-call-events", delegate: self)
        CallSession.shared.addMediaEventsListener(self)
        // Automatically register for VoIP pushes so incoming calls ring via CallKit
        // without any extra wiring in the host app.
        registerForVoIPPushes()
        #endif
    }

    // MARK: - Calls SDK Readiness

    #if canImport(CometChatCallsSDK)
    /// Notify PNkit that the CometChatCalls SDK has been initialized and is ready.
    ///
    /// Call this from your app after `CometChatCalls(callsAppSettings:onSuccess:onError:)` succeeds.
    /// If a call arrived via VoIP push before the SDK was ready (cold start), the buffered
    /// `presentCallScreen` action will fire immediately.
    public func notifyCallsSDKReady() {
        isCallsSDKReady = true
        if let pending = pendingCallPresentation {
            pendingCallPresentation = nil
            pending()
        }
    }

    /// The session ID of the currently active call, if any.
    public var activeCallSessionId: String? {
        return activeCall?.sessionID
    }

    /// Internal: Ensures the delegate's `presentCallScreen` is only called once the Calls SDK is ready.
    /// Also configures the audio session before presenting.
    func presentCallWhenReady(call: Call, sessionId: String) {
        let action: () -> Void = { [weak self] in
            self?.configureAudioSession()
            // Re-attach the media listener in case the previous session cleared it —
            // needed to mirror in-call mute/unmute onto the native CallKit screen.
            if let self = self {
                CallSession.shared.removeMediaEventsListener(self)
                CallSession.shared.addMediaEventsListener(self)
            }
            self?.delegate?.presentCallScreen(for: call, sessionId: sessionId)
        }

        if isCallsSDKReady {
            action()
        } else {
            pendingCallPresentation = action
            print("CometChatPushNotifications: [VoIP] Calls SDK not ready — buffering presentCallScreen (sessionId=\(sessionId))")
            // Safety timeout: execute after 3s even if SDK hasn't confirmed ready
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                if let pending = self?.pendingCallPresentation {
                    self?.pendingCallPresentation = nil
                    print("CometChatPushNotifications: [VoIP] Safety timeout — executing buffered presentCallScreen")
                    pending()
                }
            }
        }
    }
    #endif

    // MARK: - Private Helpers

    /// Returns `true` if the framework is initialized; otherwise logs a warning and returns `false`.
    /// Use this at the top of public methods that require prior initialization.
    func guardInitialized() -> Bool {
        if !isInitialized {
            print("CometChatPushNotifications: Not initialized. Call initialize(config:) first.")
            return false
        }
        return true
    }

    // MARK: - Safe Session End

    #if canImport(CometChatCallsSDK)
    /// Safely ends the local Calls SDK session exactly once per call.
    /// Guarded twice: `hasEndedCurrentSession` prevents double teardown (which
    /// corrupts the Calls SDK), and `isCallSessionActive()` makes it a no-op when
    /// the session already ended elsewhere (e.g. the in-call UI's End button).
    func safeEndSession() {
        guard !hasEndedCurrentSession else {
            print("CometChatPushNotifications: [VoIP] safeEndSession — already called for this call, skipping")
            return
        }
        hasEndedCurrentSession = true

        // The Calls SDK has two session flows:
        // - New flow (SessionSettings): tracked by CallSession.shared → leaveSession()
        // - Legacy flow (CallSettings / startSession, used by CometChatOngoingCall):
        //   NOT tracked by CallSession.shared → must use the static endSession()
        let newFlowActive = CallSession.shared.isCallSessionActive()
        print("CometChatPushNotifications: [VoIP] safeEndSession — CallSession.isCallSessionActive=\(newFlowActive)")
        if newFlowActive {
            print("CometChatPushNotifications: [VoIP] safeEndSession — leaving session via CallSession.leaveSession()")
            CallSession.shared.leaveSession()
        } else {
            print("CometChatPushNotifications: [VoIP] safeEndSession — ending legacy session via CometChatCalls.endSession()")
            CometChatCalls.endSession()
        }
        print("CometChatPushNotifications: [VoIP] safeEndSession — done")
    }
    #endif // canImport(CometChatCallsSDK)

    // MARK: - APNs

    /// Registers an APNs device token with the CometChat server.
    ///
    /// The token is always persisted locally so that `onLoginSuccess` can re-register it
    /// even if this method is called before `initialize(config:)` or before the user logs in.
    ///
    /// - Parameters:
    ///   - deviceToken: The token from `didRegisterForRemoteNotificationsWithDeviceToken`.
    ///   - onSuccess: Optional. Called with the hex token once server registration succeeds.
    ///   - onError: Optional. Called if server registration fails. Registration outcomes are
    ///     also reported via `onPushTokenRegistered(platform:)` / `onPushTokenRegistrationFailed`
    ///     on the delegate.
    public func registerDeviceToken(
        _ deviceToken: Data,
        onSuccess: ((String) -> Void)? = nil,
        onError: ((CometChatException) -> Void)? = nil
    ) {
        // Always store the token regardless of initialization state.
        // The system can deliver the token before initialize() is called.
        let hexString = deviceToken.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(hexString, forKey: "pnkit.apns")

        // Only attempt server registration if initialized and configured.
        guard guardInitialized(), let config = config else {
            onError?(CometChatException(
                errorCode: "ERR_PNKIT_NOT_INITIALIZED",
                errorDescription: "CometChatPushNotifications is not initialized. The token was cached and will be registered automatically on login after initialize(config:) is called."
            ))
            return
        }

        // Registration requires an authenticated user — before login the server rejects
        // the request. The cached token is registered automatically by the login listener.
        guard CometChat.getLoggedInUser() != nil else {
            print("CometChatPushNotifications: APNs token cached — no user logged in yet, will register on login.")
            return
        }

        CometChatNotifications.registerPushToken(
            pushToken: hexString,
            platform: .APNS_IOS_DEVICE,
            providerId: config.providerId,
            onSuccess: { [weak self] success in
                print("CometChatPushNotifications: APNs token registered successfully.")
                self?.delegate?.onPushTokenRegistered(platform: .apns)
                onSuccess?(hexString)
            },
            onError: { [weak self] error in
                print("CometChatPushNotifications: APNs token registration failed — \(error.errorDescription)")
                self?.delegate?.onPushTokenRegistrationFailed(platform: .apns, error: error)
                onError?(error)
            }
        )
    }

    /// Forward `application(_:didFailToRegisterForRemoteNotificationsWithError:)` here.
    ///
    /// Logs the failure and reports it via the delegate so misconfigured entitlements
    /// or provisioning profiles are caught during development.
    public func handleRegistrationFailure(_ error: Error) {
        print("CometChatPushNotifications: Failed to register for remote notifications — \(error.localizedDescription)")
        delegate?.onPushTokenRegistrationFailed(
            platform: .apns,
            error: CometChatException(
                errorCode: "ERR_APNS_REGISTRATION_FAILED",
                errorDescription: error.localizedDescription
            )
        )
    }

    // MARK: - FCM

    #if canImport(FirebaseMessaging)
    /// Registers an FCM token with the CometChat server.
    public func registerFCMToken(
        _ token: String,
        onSuccess: ((String) -> Void)? = nil,
        onError: ((CometChatException) -> Void)? = nil
    ) {
        // Always cache the token so onLoginSuccess can re-register it later.
        UserDefaults.standard.set(token, forKey: "pnkit.fcm")

        guard guardInitialized(), let config = config else {
            onError?(CometChatException(
                errorCode: "ERR_PNKIT_NOT_INITIALIZED",
                errorDescription: "CometChatPushNotifications is not initialized. The token was cached and will be registered automatically on login after initialize(config:) is called."
            ))
            return
        }

        // Registration requires an authenticated user — the login listener registers
        // the cached token after login.
        guard CometChat.getLoggedInUser() != nil else {
            print("CometChatPushNotifications: FCM token cached — no user logged in yet, will register on login.")
            return
        }

        CometChatNotifications.registerPushToken(
            pushToken: token,
            platform: .FCM_IOS,
            providerId: config.providerId,
            onSuccess: { [weak self] success in
                print("CometChatPushNotifications: FCM token registered successfully.")
                self?.delegate?.onPushTokenRegistered(platform: .fcm)
                onSuccess?(token)
            },
            onError: { [weak self] error in
                print("CometChatPushNotifications: FCM token registration failed — \(error.errorDescription)")
                self?.delegate?.onPushTokenRegistrationFailed(platform: .fcm, error: error)
                onError?(error)
            }
        )
    }

    /// Called when the FCM token refreshes. Re-registers the new token.
    public func fcmTokenDidRefresh(_ token: String) {
        registerFCMToken(token)
    }
    #endif // canImport(FirebaseMessaging)

    // MARK: - Foreground Notification Handling

    public func setActiveConversation(userId: String) {
        activeConversationId = userId
        activeConversationType = "user"
    }

    public func setActiveConversation(groupId: String) {
        activeConversationId = groupId
        activeConversationType = "group"
    }

    public func clearActiveConversation() {
        activeConversationId = nil
        activeConversationType = nil
    }

    // MARK: - Badge Count

    public func clearBadgeCount() {
        guard config?.enableBadgeCount == true else { return }
        DispatchQueue.main.async {
            UIApplication.shared.applicationIconBadgeNumber = 0
        }
    }

    public func handleBackgroundNotification(userInfo: [AnyHashable: Any]) {
        logNotificationReceived(userInfo: userInfo, source: "background")

        // Campaign pushes delivered while the app is in the background are marked as delivered here.
        markCampaignDeliveredIfNeeded(userInfo: userInfo)

        if config?.enableBadgeCount == true,
           let unreadCount = userInfo["unreadMessageCount"] as? Int, unreadCount >= 0 {
            DispatchQueue.main.async {
                UIApplication.shared.applicationIconBadgeNumber = unreadCount
            }
        }
    }

    public func handleWillPresentNotification(
        _ notification: UNNotification,
        completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let userInfo = notification.request.content.userInfo
        logNotificationReceived(userInfo: userInfo, source: "foreground")

        // Campaign pushes arriving in the foreground are marked as delivered, then presented as-is.
        markCampaignDeliveredIfNeeded(userInfo: userInfo)

        guard let type = userInfo["type"] as? String, type == "chat" else {
            completionHandler([.banner, .sound, .badge])
            return
        }

        // If in-app (foreground) notifications are disabled, suppress all chat notifications
        // while the app is active.
        if config?.showInAppNotifications == false {
            completionHandler([])
            return
        }

        let receiverType = userInfo["receiverType"] as? String
        var shouldSuppress = false

        if receiverType == "user",
           activeConversationType == "user",
           let sender = userInfo["sender"] as? String,
           sender == activeConversationId {
            shouldSuppress = true
        } else if receiverType == "group",
                  activeConversationType == "group",
                  let receiver = userInfo["receiver"] as? String,
                  receiver == activeConversationId {
            shouldSuppress = true
        }

        if shouldSuppress {
            completionHandler([])
        } else {
            if config?.enableBadgeCount == true,
               let unreadCount = userInfo["unreadMessageCount"] as? Int, unreadCount >= 0 {
                DispatchQueue.main.async {
                    UIApplication.shared.applicationIconBadgeNumber = unreadCount
                }
            }

            if let modifier = config?.notificationContentModifier {
                let info = parseNotificationInfo(from: userInfo)
                let mutableContent = notification.request.content.mutableCopy() as! UNMutableNotificationContent
                let _ = modifier(mutableContent, info)
            }

            completionHandler([.banner, .sound, .badge])
        }
    }

    // MARK: - Notification Content Helpers

    public static func parseNotificationInfo(from userInfo: [AnyHashable: Any]) -> CometChatNotificationInfo {
        return CometChatNotificationInfo(
            type: userInfo["type"] as? String,
            receiverType: userInfo["receiverType"] as? String,
            senderUid: userInfo["sender"] as? String,
            senderName: userInfo["senderName"] as? String,
            senderAvatar: userInfo["senderAvatar"] as? String,
            receiverId: userInfo["receiver"] as? String,
            receiverName: userInfo["receiverName"] as? String,
            body: userInfo["body"] as? String,
            rawPayload: userInfo
        )
    }

    /// Instance method wrapper for internal use.
    func parseNotificationInfo(from userInfo: [AnyHashable: Any]) -> CometChatNotificationInfo {
        return CometChatPushNotifications.parseNotificationInfo(from: userInfo)
    }

    /// Logs a concise one-line summary every time a push payload reaches the SDK.
    /// Makes it obvious in the console whether notifications are arriving at all,
    /// through which path, and with what content.
    func logNotificationReceived(userInfo: [AnyHashable: Any], source: String) {
        let type = userInfo["type"] as? String
            ?? (CometChatPushNotifications.isCampaignNotification(userInfo: userInfo) ? "campaign" : "unknown")
        let sender = userInfo["senderName"] as? String ?? userInfo["sender"] as? String ?? "-"
        let receiverType = userInfo["receiverType"] as? String ?? "-"
        let body = (userInfo["body"] as? String ?? "").prefix(60)
        print("CometChatPushNotifications: 📩 Notification received [\(source)] — type=\(type), receiverType=\(receiverType), sender=\(sender), body=\"\(body)\"")
        print("CometChatPushNotifications: 📩 Full payload [\(source)]: \(userInfo)")
    }

    // MARK: - Campaign (Engagement) Notifications

    /// Returns `true` if the payload is a CometChat campaign / engagement push
    /// (sent from the dashboard, `cometchat.type == "business_messaging"`).
    public static func isCampaignNotification(userInfo: [AnyHashable: Any]) -> Bool {
        guard let cometchat = userInfo["cometchat"] as? [String: Any] else { return false }
        if let type = cometchat["type"] as? String, type == "business_messaging" {
            return true
        }
        return cometchat["campaignId"] != nil
    }

    /// Extracts the inner `cometchat` dictionary from a campaign payload.
    static func campaignPayload(from userInfo: [AnyHashable: Any]) -> [String: Any]? {
        return userInfo["cometchat"] as? [String: Any]
    }

    /// Marks a campaign push as delivered (idempotent, no-op for non-campaign payloads).
    func markCampaignDeliveredIfNeeded(userInfo: [AnyHashable: Any]) {
        guard CometChatPushNotifications.isCampaignNotification(userInfo: userInfo),
              let payload = CometChatPushNotifications.campaignPayload(from: userInfo) else { return }
        let push = PushNotification.fromPayload(payload)
        CometChat.markPushNotificationDelivered(push, onSuccess: {
            print("CometChatPushNotifications: Campaign push marked as delivered.")
        }, onError: { error in
            print("CometChatPushNotifications: Failed to mark campaign push delivered — \(error?.errorDescription ?? "unknown error")")
        })
    }

    /// Marks a campaign push as clicked (idempotent, no-op for non-campaign payloads).
    func markCampaignClickedIfNeeded(userInfo: [AnyHashable: Any]) {
        guard CometChatPushNotifications.isCampaignNotification(userInfo: userInfo),
              let payload = CometChatPushNotifications.campaignPayload(from: userInfo) else { return }
        let push = PushNotification.fromPayload(payload)
        CometChat.markPushNotificationClicked(push, onSuccess: {
            print("CometChatPushNotifications: Campaign push marked as clicked.")
        }, onError: { error in
            print("CometChatPushNotifications: Failed to mark campaign push clicked — \(error?.errorDescription ?? "unknown error")")
        })
    }
}

// MARK: - UNUserNotificationCenterDelegate

extension CometChatPushNotifications: UNUserNotificationCenterDelegate {

    /// Foreground notification handling — called when a notification arrives while app is active.
    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        handleWillPresentNotification(notification, completionHandler: completionHandler)
    }

    /// Notification tap / action handling — called when the user interacts with a notification.
    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        handleNotificationResponse(response, completionHandler: completionHandler)
    }
}

// MARK: - Audio Session

#if canImport(CometChatCallsSDK)
extension CometChatPushNotifications {

    /// Configures the audio session for a call. Called automatically before `presentCallScreen`.
    func configureAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(
                .playAndRecord,
                options: [.mixWithOthers, .allowBluetooth, .defaultToSpeaker]
            )
            try AVAudioSession.sharedInstance().setActive(true)
            print("CometChatPushNotifications: [VoIP] Audio session configured")
        } catch {
            print("CometChatPushNotifications: [VoIP] Audio session configuration failed — \(error.localizedDescription)")
        }
    }

    /// Deactivates the audio session after a call ends.
    func deactivateAudioSession() {
        try? AVAudioSession.sharedInstance().setActive(false)
    }
}
#endif

// MARK: - Call Lifecycle Management (WebRTC End Handling)

#if canImport(CometChatCallsSDK)
extension CometChatPushNotifications {

    /// Full call cleanup: ends the CometChat call on the server, tears down WebRTC,
    /// clears CallKit, and notifies the delegate via `onCallCleanupComplete()`.
    ///
    /// Called internally when the call ends (remote hangup, SDK event, etc.)
    func performFullCallCleanup() {
        guard !isCleaningUp else {
            print("CometChatPushNotifications: [VoIP] performFullCallCleanup skipped — already cleaning up")
            return
        }
        isCleaningUp = true
        print("CometChatPushNotifications: [VoIP] performFullCallCleanup — sessionId=\(activeCall?.sessionID ?? "nil"), hasEndedCurrentSession=\(hasEndedCurrentSession)")

        if let sessionId = activeCall?.sessionID {
            CometChat.endCall(sessionID: sessionId, onSuccess: { [weak self] _ in
                print("CometChatPushNotifications: [VoIP] performFullCallCleanup — server endCall succeeded")
                self?.finalizeCleanup()
            }, onError: { [weak self] error in
                print("CometChatPushNotifications: [VoIP] performFullCallCleanup — server endCall failed: \(error?.errorDescription ?? "unknown") — continuing cleanup")
                self?.finalizeCleanup()
            })
        } else {
            print("CometChatPushNotifications: [VoIP] performFullCallCleanup — no active sessionId, finalizing directly")
            finalizeCleanup()
        }
    }

    /// Final cleanup after server call ended: WebRTC + CallKit + state + delegate notification.
    private func finalizeCleanup() {
        print("CometChatPushNotifications: [VoIP] finalizeCleanup — ending local session")
        safeEndSession()
        print("CometChatPushNotifications: [VoIP] finalizeCleanup — clearing CallKit (hasUUID=\(activeCallUUID != nil))")
        endCallKitSessionInternal()
        deactivateAudioSession()
        isCleaningUp = false

        DispatchQueue.main.async { [weak self] in
            print("CometChatPushNotifications: [VoIP] finalizeCleanup — notifying host via onCallCleanupComplete")
            self?.delegate?.onCallCleanupComplete()
        }
    }

    /// Internal version of endCallKitSession that doesn't check isCleaningUp (used by finalizeCleanup).
    private func endCallKitSessionInternal() {
        if let uuid = activeCallUUID {
            provider?.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
        }
        activeCallUUID = nil
        activeCall = nil
        currentCallMuteState = false
    }
}
#endif

// MARK: - CometChatCalls SDK Re-initialization

#if canImport(CometChatCallsSDK)
extension CometChatPushNotifications {

    /// Notifies PNkit that the Calls SDK has been re-initialized after a call cleanup.
    /// The host app is responsible for the actual re-initialization and login.
    /// Call `notifyCallsSDKReady()` after your re-init + login completes.
    ///
    /// This is a convenience alias — functionally identical to `notifyCallsSDKReady()`.
    public func callsSDKReinitComplete() {
        isCallsSDKReady = true
        executePendingCallIfNeeded()
    }

    /// Executes any buffered presentCallScreen action after SDK is ready.
    private func executePendingCallIfNeeded() {
        if let pending = pendingCallPresentation {
            pendingCallPresentation = nil
            pending()
        }
    }
}
#endif

