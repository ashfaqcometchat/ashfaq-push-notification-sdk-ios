//
//  LoginHandler.swift
//  CometChatPushNotifications
//

import Foundation
import UIKit
import CometChatSDK

extension CometChatPushNotifications: CometChatSDK.CometChatLoginDelegate {

    public func onLoginSuccess(user: CometChatSDK.User) {
        guard let config = config else { return }
        
        // Re-register all cached tokens with the CometChat server.
        if let apnsToken = UserDefaults.standard.string(forKey: "pnkit.apns") {
            CometChatNotifications.registerPushToken(
                pushToken: apnsToken,
                platform: .APNS_IOS_DEVICE,
                providerId: config.providerId,
                onSuccess: { [weak self] success in
                    print("CometChatPushNotifications: APNs token re-registered on login.")
                    self?.delegate?.onPushTokenRegistered(platform: .apns)
                },
                onError: { [weak self] error in
                    print("CometChatPushNotifications: APNs token re-registration failed — \(error.errorDescription)")
                    self?.delegate?.onPushTokenRegistrationFailed(platform: .apns, error: error)
                }
            )
        }

        #if canImport(FirebaseMessaging)
        if let fcmToken = UserDefaults.standard.string(forKey: "pnkit.fcm") {
            CometChatNotifications.registerPushToken(
                pushToken: fcmToken,
                platform: .FCM_IOS,
                providerId: config.providerId,
                onSuccess: { [weak self] success in
                    print("CometChatPushNotifications: FCM token re-registered on login.")
                    self?.delegate?.onPushTokenRegistered(platform: .fcm)
                },
                onError: { [weak self] error in
                    print("CometChatPushNotifications: FCM token re-registration failed — \(error.errorDescription)")
                    self?.delegate?.onPushTokenRegistrationFailed(platform: .fcm, error: error)
                }
            )
        }
        #endif

        #if canImport(CometChatCallsSDK)
        if let voipToken = UserDefaults.standard.string(forKey: "pnkit.voip") {
            CometChatNotifications.registerPushToken(
                pushToken: voipToken,
                platform: .APNS_IOS_VOIP,
                providerId: config.providerId,
                onSuccess: { [weak self] success in
                    print("CometChatPushNotifications: VoIP token re-registered on login.")
                    self?.delegate?.onPushTokenRegistered(platform: .voip)
                },
                onError: { [weak self] error in
                    print("CometChatPushNotifications: VoIP token re-registration failed — \(error.errorDescription)")
                    self?.delegate?.onPushTokenRegistrationFailed(platform: .voip, error: error)
                }
            )
        }
        #endif
    }

    public func onLoginFailed(error: CometChatSDK.CometChatException?) {
        // No-op
    }

    public func onLogoutSuccess() {
        #if canImport(CometChatCallsSDK)
        // Clear active call state BEFORE logout
        endCallKitSession()
        #endif
        
        // Unregister tokens from CometChat server so the logged-out user
        // stops receiving notifications on this device.
        CometChatNotifications.unregisterPushToken(
            onSuccess: { success in
                print("CometChatPushNotifications: Push token unregistered from server.")
            },
            onError: { error in
                print("CometChatPushNotifications: Failed to unregister push token — \(error.errorDescription)")
            }
        )
        
        // NOTE: We intentionally do NOT clear the local token cache (pnkit.apns, pnkit.voip, pnkit.fcm).
        // These tokens are device-bound — the system only delivers them once per app launch.
        // If we clear them here, the next login won't be able to re-register them
        // (since didRegisterForRemoteNotificationsWithDeviceToken won't fire again).
        // onLoginSuccess will re-register the stored tokens for the new user.
        
        // Clear badge on logout
        DispatchQueue.main.async {
            UIApplication.shared.applicationIconBadgeNumber = 0
        }
    }

    public func onLogoutFailed(error: CometChatSDK.CometChatException?) {
        print("CometChatPushNotifications: Logout failed — \(error?.errorDescription ?? "unknown error")")
    }
}
