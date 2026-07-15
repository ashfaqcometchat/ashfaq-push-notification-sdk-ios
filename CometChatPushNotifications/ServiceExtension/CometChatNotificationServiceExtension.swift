//
//  CometChatNotificationServiceExtension.swift
//  CometChatPushNotifications
//
//  Drop-in base class for a Notification Service Extension target.
//  Subclass this in your extension and everything below works out of the box:
//
//  ```swift
//  import CometChatPushNotificationsSwift
//
//  class NotificationService: CometChatNotificationServiceExtension {}
//  ```
//
//  What it does automatically:
//  - Marks chat messages and campaign pushes as delivered on the CometChat server.
//  - Attaches the sender's avatar to chat notifications.
//  - Attaches the campaign image to engagement notifications.
//  - Strips markdown formatting from the notification body.
//
//  Configure the App Group either by adding a `CometChatExtensionGroupID` string entry
//  to the extension's Info.plist, or by overriding `extensionGroupID`.
//
//  NOTE: This file must stay extension-safe — do not reference UIApplication here.
//

import Foundation
import UserNotifications
import CometChatSDK

open class CometChatNotificationServiceExtension: UNNotificationServiceExtension {

    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var bestAttemptContent: UNMutableNotificationContent?

    // MARK: - Customization Points

    /// The App Group identifier shared with the main app, used by the CometChat SDK to
    /// de-duplicate delivery receipts. By default this is read from the extension's
    /// Info.plist key `CometChatExtensionGroupID`. Override to supply it in code.
    open var extensionGroupID: String? {
        return Bundle.main.object(forInfoDictionaryKey: "CometChatExtensionGroupID") as? String
    }

    /// Whether markdown formatting is stripped from the notification body. Defaults to `true`.
    open var stripsMarkdown: Bool { return true }

    /// Whether media (sender avatar / campaign image) is attached to the notification.
    /// Defaults to `true`.
    open var attachesMedia: Bool { return true }

    /// Last-chance hook to modify the notification content before it is presented.
    /// Called after delivery receipts, media attachment, and markdown stripping.
    /// The default implementation returns the content unchanged.
    open func finalizeContent(_ content: UNMutableNotificationContent) -> UNMutableNotificationContent {
        return content
    }

    // MARK: - UNNotificationServiceExtension

    open override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        self.contentHandler = contentHandler
        bestAttemptContent = request.content.mutableCopy() as? UNMutableNotificationContent

        guard let content = bestAttemptContent else {
            contentHandler(request.content)
            return
        }

        if let groupID = extensionGroupID {
            CometChat.setExtensionGroupID(id: groupID)
        }

        let userInfo = content.userInfo
        print("CometChatPushNotifications: 📩 Notification received [service-extension] — payload: \(userInfo)")

        if CometChatPushNotifications.isCampaignNotification(userInfo: userInfo) {
            handleCampaignNotification(content: content)
        } else {
            handleChatNotification(content: content)
        }
    }

    open override func serviceExtensionTimeWillExpire() {
        // Deliver the best attempt so the user still sees the notification.
        if let contentHandler = contentHandler, let content = bestAttemptContent {
            contentHandler(finalizeContent(content))
        }
    }

    // MARK: - Chat Notifications

    private func handleChatNotification(content: UNMutableNotificationContent) {
        // Mark the message as delivered on the CometChat server.
        CometChat.markAsDeliveredFromNotification(payload: content.userInfo)

        if stripsMarkdown {
            content.body = MarkdownStripper.stripMarkdown(content.body)
        }

        guard attachesMedia,
              let avatarURLString = content.userInfo["senderAvatar"] as? String,
              let avatarURL = URL(string: avatarURLString) else {
            deliver(content)
            return
        }

        attachMedia(from: avatarURL, identifier: "cometchat-avatar", to: content) { [weak self] in
            self?.deliver(content)
        }
    }

    // MARK: - Campaign Notifications

    private func handleCampaignNotification(content: UNMutableNotificationContent) {
        // Mark the campaign push as delivered on the CometChat server.
        CometChat.markAsDeliveredFromNotification(payload: content.userInfo)

        let userInfo = content.userInfo
        let imageURLString = userInfo["image"] as? String
            ?? userInfo["imageUrl"] as? String
            ?? userInfo["media"] as? String

        guard attachesMedia,
              let urlString = imageURLString,
              let imageURL = URL(string: urlString) else {
            deliver(content)
            return
        }

        attachMedia(from: imageURL, identifier: "cometchat-campaign-image", to: content) { [weak self] in
            self?.deliver(content)
        }
    }

    // MARK: - Helpers

    private func deliver(_ content: UNMutableNotificationContent) {
        contentHandler?(finalizeContent(content))
    }

    /// Downloads the media at `url` and attaches it to the notification content.
    /// Always calls `completion`, whether or not the attachment succeeds.
    private func attachMedia(
        from url: URL,
        identifier: String,
        to content: UNMutableNotificationContent,
        completion: @escaping () -> Void
    ) {
        let task = URLSession.shared.downloadTask(with: url) { localURL, _, error in
            defer { completion() }
            guard let localURL = localURL, error == nil else { return }

            do {
                let fileManager = FileManager.default
                var fileName = url.lastPathComponent
                if fileName.isEmpty { fileName = "\(identifier).png" }
                // Notification attachments require a recognizable file extension.
                if (fileName as NSString).pathExtension.isEmpty { fileName += ".png" }

                let destURL = fileManager.temporaryDirectory
                    .appendingPathComponent("\(UUID().uuidString)-\(fileName)")
                try fileManager.moveItem(at: localURL, to: destURL)

                let attachment = try UNNotificationAttachment(identifier: identifier, url: destURL, options: nil)
                content.attachments = [attachment]
            } catch {
                // Attachment is best-effort; the notification is delivered without it.
            }
        }
        task.resume()
    }
}
