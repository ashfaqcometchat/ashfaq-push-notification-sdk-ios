Pod::Spec.new do |s|
  s.name             = 'CometChatPushNotifications'
  s.version          = '1.0.0'
  s.summary          = 'Drop-in push notifications and VoIP calling for CometChat iOS apps.'
  s.description      = <<-DESC
    CometChatPushNotifications handles the entire push notification and VoIP calling
    integration for CometChat: APNs/FCM token registration, foreground notification
    presentation and suppression, quick reply, notification taps, campaign engagement
    receipts, a drop-in Notification Service Extension base class (delivery receipts,
    avatars, rich media), and full PushKit + CallKit incoming call handling.
  DESC
  s.homepage         = 'https://www.cometchat.com'
  s.license          = { :type => 'Commercial', :text => 'Copyright © CometChat Inc. All rights reserved.' }
  s.author           = { 'CometChat' => 'support@cometchat.com' }
  s.source           = { :git => 'https://github.com/cometchat/push-notifications-ios.git', :tag => s.version.to_s }

  s.platform         = :ios, '15.0'
  s.swift_version    = '5.0'
  s.module_name      = 'CometChatPushNotificationsSwift'

  # Core (push notifications) + Calls (VoIP/CallKit) by default.
  # Use pod 'CometChatPushNotifications/Core' for a push-only integration.
  s.default_subspecs = ['Core', 'Calls']

  s.subspec 'Core' do |core|
    core.source_files = 'CometChatPushNotifications/**/*.swift'
    core.exclude_files = 'CometChatPushNotifications/CometChatPNkit.docc/**/*'
    # NOTE: The CometChatSDK 4.1.x CocoaPods artifact's swiftinterface imports
    # CometChatStarscream but does not ship that module. Until the SDK pod is fixed,
    # consumers must also add the vendored CometChatStarscream pod (see Vendor/).
    core.dependency 'CometChatSDK', '~> 4.1'
    core.frameworks = 'UserNotifications'
  end

  s.subspec 'Calls' do |calls|
    calls.dependency 'CometChatPushNotifications/Core'
    # CallSession / MediaEventsListener (mute sync with CallKit) require CallsSDK 5.x.
    calls.dependency 'CometChatCallsSDK', '>= 5.0.0'
    calls.frameworks = 'PushKit', 'CallKit', 'AVFAudio'
  end

  s.subspec 'FCM' do |fcm|
    fcm.dependency 'CometChatPushNotifications/Core'
    fcm.dependency 'FirebaseMessaging'
  end
end
