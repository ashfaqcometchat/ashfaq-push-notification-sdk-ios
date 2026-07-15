//
//  CometChatPNKit+NotificationHandler.swift
//  CometChatPushNotifications
//

import Foundation
import UIKit
import CometChatSDK
import UserNotifications

extension CometChatPushNotifications {

    /// Handles the user's response to a delivered notification — either a tap or a quick-reply action.
    ///
    /// For quick-reply (`REPLY_ACTION`): extracts the reply text and sends it as a `TextMessage`
    /// to the appropriate conversation via the CometChat SDK.
    ///
    /// For a standard tap: parses the payload's `receiverType` to determine whether to navigate
    /// to a user chat, group chat, or the default screen, and calls the corresponding delegate method.
    ///
    /// Also updates the app badge count from the payload if `unreadMessageCount` is present.
    ///
    /// - Parameters:
    ///   - response: The notification response from `UNUserNotificationCenter`.
    ///   - completionHandler: The completion handler to call when processing is finished.
    public func handleNotificationResponse(
        _ response: UNNotificationResponse,
        completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        logNotificationReceived(userInfo: userInfo, source: "tap: \(response.actionIdentifier)")

        // Task 6.2: Update badge count from payload (covers background notifications).
        if config?.enableBadgeCount == true,
           let unreadCount = userInfo["unreadMessageCount"] as? Int, unreadCount >= 0 {
            DispatchQueue.main.async {
                UIApplication.shared.applicationIconBadgeNumber = unreadCount
            }
        }

        // Campaign / engagement push — mark clicked and let the host app open its notifications feed.
        if CometChatPushNotifications.isCampaignNotification(userInfo: userInfo) {
            markCampaignClickedIfNeeded(userInfo: userInfo)
            delegate?.navigateToNotificationsFeed()
            completionHandler()
            return
        }

        // Task 6.1: Handle quick-reply action.
        if response.actionIdentifier == "REPLY_ACTION",
           let textResponse = response as? UNTextInputNotificationResponse {
            let replyText = textResponse.userText
            let receiverType = userInfo["receiverType"] as? String

            if receiverType == "user", let senderUid = userInfo["sender"] as? String {
                let textMessage = TextMessage(
                    receiverUid: senderUid,
                    text: replyText,
                    receiverType: .user
                )
                CometChat.sendTextMessage(
                    message: textMessage,
                    onSuccess: { _ in
                        print("CometChatPushNotifications: Quick-reply sent successfully.")
                    },
                    onError: { error in
                        print("CometChatPushNotifications: Quick-reply failed — \(error?.errorDescription ?? "unknown error")")
                    }
                )
            } else if receiverType == "group", let receiverGuid = userInfo["receiver"] as? String {
                let textMessage = TextMessage(
                    receiverUid: receiverGuid,
                    text: replyText,
                    receiverType: .group
                )
                CometChat.sendTextMessage(
                    message: textMessage,
                    onSuccess: { _ in
                        print("CometChatPushNotifications: Quick-reply sent successfully.")
                    },
                    onError: { error in
                        print("CometChatPushNotifications: Quick-reply failed — \(error?.errorDescription ?? "unknown error")")
                    }
                )
            }

            completionHandler()
            return
        }

        // Task 6.1: Handle notification tap — navigate via delegate.
        guard delegate != nil else {
            print("CometChatPushNotifications: No delegate set. Navigation event dropped.")
            completionHandler()
            return
        }

        let type = userInfo["type"] as? String
        let receiverType = userInfo["receiverType"] as? String

        if type == "chat" || type == "call" {
            if receiverType == "user" {
                let senderUid = userInfo["sender"] as? String ?? ""
                let senderName = userInfo["senderName"] as? String ?? ""
                let user = User(uid: senderUid, name: senderName)
                if let avatarUrl = userInfo["senderAvatar"] as? String {
                    user.avatar = avatarUrl
                }
                delegate?.navigateToChat(for: user)
            } else if receiverType == "group" {
                let receiverGuid = userInfo["receiver"] as? String ?? ""
                let receiverName = userInfo["receiverName"] as? String ?? ""
                let group = Group(guid: receiverGuid, name: receiverName, groupType: .public, password: nil)
                delegate?.navigateToChat(for: group)
            } else {
                delegate?.navigateToDefaultScreen()
            }
        } else {
            delegate?.navigateToDefaultScreen()
        }

        completionHandler()
    }
}
