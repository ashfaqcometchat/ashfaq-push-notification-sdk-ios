# CometChatPushNotifications

Drop-in push notifications and VoIP calling for CometChat iOS apps.

Everything the CometChat push-notification sample app wires up by hand — token registration, foreground presentation, notification taps, quick reply, campaign receipts, delivery receipts, PushKit, CallKit — is handled inside this SDK. You integrate it with a handful of lines.

## What you get

| Feature | Handled by the SDK |
| --- | --- |
| APNs device token registration (login/logout aware) | ✅ automatic |
| VoIP (PushKit) token registration | ✅ automatic |
| FCM token registration | ✅ (when built with FirebaseMessaging) |
| Permission prompt + `registerForRemoteNotifications` | ✅ automatic |
| Foreground banner presentation & active-chat suppression | ✅ automatic |
| Badge count updates from payload | ✅ automatic |
| Quick reply from the notification | ✅ automatic |
| Notification tap → open the right chat | ✅ via one delegate method |
| Campaign pushes: delivered/clicked receipts | ✅ automatic |
| Delivery receipts + avatar/rich media in notifications | ✅ one-line service extension |
| Incoming calls: CallKit (background) + in-app call UI (foreground) | ✅ automatic |
| Accept / decline / busy / missed-call handling | ✅ automatic |

## Installation

### Swift Package Manager

Add the package to your app target. It pulls `CometChatSDK` and `CometChatCallsSDK` automatically:

```
https://<your-git-host>/CometChatPushNotifications
```

### CocoaPods

```ruby
# Push + Calls (default)
pod 'CometChatPushNotifications'

# Push only
pod 'CometChatPushNotifications/Core'

# Add FCM support
pod 'CometChatPushNotifications/FCM'
```

## Prerequisites

1. In the CometChat dashboard, enable **Push Notifications v2** and add your APNs credentials. Note the **Provider ID**.
2. In Xcode, add these capabilities to your app target:
   - **Push Notifications**
   - **Background Modes** → check *Voice over IP* and *Remote notifications*

## Integrate in your app (3 steps)

### 1. Initialize

After `CometChat.init(...)`, add:

```swift
import CometChatPushNotificationsSwift

CometChatPushNotifications.shared.initialize(config: .init(
    providerId: "YOUR_PROVIDER_ID",
    extensionGroupID: "group.com.yourcompany.yourapp"   // optional, see extension step
))
CometChatPushNotifications.shared.delegate = self
```

This requests notification permission, registers for remote + VoIP pushes, listens for login/logout to (re-)register and unregister tokens, and takes over `UNUserNotificationCenter` handling.

### 2. Forward the APNs token

In your `AppDelegate`:

```swift
func application(_ application: UIApplication,
                 didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    CometChatPushNotifications.shared.registerDeviceToken(deviceToken)
    // Optional typed callbacks:
    // CometChatPushNotifications.shared.registerDeviceToken(deviceToken,
    //     onSuccess: { token in ... }, onError: { error in ... })
}

// Recommended — surfaces entitlement/provisioning issues during development:
func application(_ application: UIApplication,
                 didFailToRegisterForRemoteNotificationsWithError error: Error) {
    CometChatPushNotifications.shared.handleRegistrationFailure(error)
}

// Optional — for silent/background pushes (campaign receipts, badge):
func application(_ application: UIApplication,
                 didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                 fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
    CometChatPushNotifications.shared.handleBackgroundNotification(userInfo: userInfo)
    completionHandler(.newData)
}
```

That's the only AppDelegate code required.

### 3. Implement the delegate

```swift
extension MyRootCoordinator: CometChatPushNotificationsDelegate {

    func navigateToChat(for user: User)  { /* push your 1-1 chat screen */ }
    func navigateToChat(for group: Group) { /* push your group chat screen */ }

    // Calls — the call is ALREADY accepted on the server when this fires.
    // Present your call UI and start the WebRTC session (generate token + start session).
    func presentCallScreen(for call: Call, sessionId: String) { /* present ongoing-call UI */ }

    // Dismiss your call UI; PNkit has already ended the call/CallKit session.
    func onCallCleanupComplete() { /* dismiss call UI */ }

    // Optional observability hooks:
    func onCallMissed(call: Call, reason: CometChatMissedCallReason) { /* update call log/badge */ }
    func onPushTokenRegistrationFailed(platform: CometChatPushTokenPlatform, error: CometChatException) {
        // Fires for automatic registrations too (VoIP capture, login re-registration) —
        // the fastest way to catch a wrong provider ID.
    }
}
```

All delegate methods are optional — override only what you need.

### Calls SDK readiness (cold start)

If a VoIP push wakes the app before your Calls SDK is initialized, PNkit buffers the `presentCallScreen` callback. Tell it when you're ready:

```swift
CometChatCalls.init(callsAppSettings: settings, onSuccess: { _ in
    CometChatPushNotifications.shared.notifyCallsSDKReady()
}, onError: { _ in })
```

## Notification Service Extension (recommended)

Gives you delivery receipts, sender avatars, campaign images, and markdown-free notification text.

1. In Xcode: **File → New → Target → Notification Service Extension**.
2. Add an **App Group** (e.g. `group.com.yourcompany.yourapp`) to BOTH the app target and the extension target, and pass the same ID as `extensionGroupID` in step 1 above.
3. Link `CometChatPushNotificationsSwift` to the extension target and replace the generated class with:

```swift
import CometChatPushNotificationsSwift

class NotificationService: CometChatNotificationServiceExtension {}
```

4. Add a String entry `CometChatExtensionGroupID` = your App Group ID to the extension's **Info.plist** (or override the `extensionGroupID` property instead).

Optional overrides: `stripsMarkdown`, `attachesMedia`, and `finalizeContent(_:)` for last-chance content customization.

## Configuration reference

```swift
CometChatPushNotificationsConfig(
    providerId: "...",                    // required — from the CometChat dashboard
    callkitIconName: "callkit-icon",      // asset shown in the native call UI
    callkitRingtoneName: "ringtone.caf",  // bundled ringtone for CallKit
    enableBadgeCount: true,               // auto badge from payload
    showInAppNotifications: true,         // banners while app is foregrounded
    extensionGroupID: "group...",         // App Group shared with the service extension
    foregroundCallPresentation: .callKit, // .callKit (native, default) | .inApp | .none
    incomingCallStyle: nil,               // CometChatIncomingCallStyle for the .inApp call UI
    notificationContentModifier: nil      // customize foreground notification content
)
```

## Other useful APIs

```swift
// Suppress banners for the conversation currently on screen:
CometChatPushNotifications.shared.setActiveConversation(userId: "uid")
CometChatPushNotifications.shared.setActiveConversation(groupId: "guid")
CometChatPushNotifications.shared.clearActiveConversation()

// Badge:
CometChatPushNotifications.shared.clearBadgeCount()

// Calls:
CometChatPushNotifications.shared.activeCallSessionId   // current call session, if any
CometChatPushNotifications.shared.endActiveCall()       // end call + CallKit + cleanup

// Mute sync — call from your in-call UI's mute button; the native CallKit screen
// and the Calls SDK audio stay in sync automatically. Muting from the CallKit
// screen also mutes the Calls SDK and fires onCallMuteStateChanged(isMuted:).
CometChatPushNotifications.shared.setCallMuted(true)
```

## Campaign (engagement) notifications

Campaign pushes sent from the CometChat dashboard are automatically marked **delivered** (foreground, background, and in the service extension) and **clicked** (on tap). To route the user somewhere specific on tap, implement:

```swift
func navigateToNotificationsFeed() { /* open your in-app notifications screen */ }
```

## FCM instead of APNs

Add the `FCM` subspec (or FirebaseMessaging via SPM to your app + this package's build), configure Firebase as usual, and forward the token:

```swift
func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
    if let token = fcmToken {
        CometChatPushNotifications.shared.registerFCMToken(token)
    }
}
```

APNs is the recommended mode on iOS.
