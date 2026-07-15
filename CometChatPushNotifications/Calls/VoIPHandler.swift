//
//  CometChatPNKit+VoIP.swift
//  CometChatPushNotifications
//

#if canImport(CometChatCallsSDK)

import Foundation
import UIKit
import PushKit
import CallKit
import AVFAudio
import CometChatSDK
import CometChatCallsSDK
import UserNotifications

// MARK: - VoIP Push Registration

extension CometChatPushNotifications: PKPushRegistryDelegate {

    public func registerForVoIPPushes() {
        guard guardInitialized() else { return }
        // Idempotent — initialize() registers automatically, and host apps may also
        // call this explicitly. A second PKPushRegistry would deliver every VoIP push
        // twice (the duplicate "initiated" would busy-reject the very call being shown).
        if voipRegistry != nil {
            print("CometChatPushNotifications: [VoIP] Already registered for VoIP pushes — skipping")
            return
        }
        let registry = PKPushRegistry(queue: .main)
        registry.delegate = self
        registry.desiredPushTypes = [.voIP]
        voipRegistry = registry
        print("CometChatPushNotifications: [VoIP] Registered for VoIP pushes")
    }

    // MARK: PKPushRegistryDelegate

    public func pushRegistry(_ registry: PKPushRegistry,
                             didUpdate pushCredentials: PKPushCredentials,
                             for type: PKPushType) {
        guard type == .voIP else { return }
        let hexToken = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(hexToken, forKey: "pnkit.voip")
        print("CometChatPushNotifications: [VoIP] VoIP token received — \(hexToken.prefix(12))...")

        // Registration requires an authenticated user — the login listener registers
        // the cached token after login.
        guard CometChat.getLoggedInUser() != nil else {
            print("CometChatPushNotifications: [VoIP] VoIP token cached — no user logged in yet, will register on login.")
            return
        }

        CometChatNotifications.registerPushToken(
            pushToken: hexToken,
            platform: .APNS_IOS_VOIP,
            providerId: config?.providerId ?? "",
            onSuccess: { [weak self] success in
                print("CometChatPushNotifications: [VoIP] VoIP token registered successfully")
                self?.delegate?.onPushTokenRegistered(platform: .voip)
            },
            onError: { [weak self] error in
                print("CometChatPushNotifications: [VoIP] VoIP token registration failed — \(error.errorDescription)")
                self?.delegate?.onPushTokenRegistrationFailed(platform: .voip, error: error)
            }
        )
    }

    public func pushRegistry(_ registry: PKPushRegistry,
                             didInvalidatePushTokenFor type: PKPushType) {
        print("CometChatPushNotifications: [VoIP] Push token invalidated — re-registering")
        registerForVoIPPushes()
    }

    public func pushRegistry(_ registry: PKPushRegistry,
                             didReceiveIncomingPushWith payload: PKPushPayload,
                             for type: PKPushType,
                             completion: @escaping () -> Void) {
        let dictionaryPayload = payload.dictionaryPayload
        let callAction = dictionaryPayload["callAction"] as? String ?? ""
        let pushType = dictionaryPayload["type"] as? String ?? ""
        let sessionId = dictionaryPayload["sessionId"] as? String ?? ""

        print("CometChatPushNotifications: [VoIP] Received push — type=\(pushType), callAction=\(callAction), sessionId=\(sessionId)")

        if pushType == "call" && callAction == "initiated" {
            print("CometChatPushNotifications: [VoIP] Branch: normal incoming call")
            handleIncomingVoIPPush(payload: dictionaryPayload)
        } else if pushType == "call" {
            if activeCallUUID != nil {
                print("CometChatPushNotifications: [VoIP] Branch: state change for active call — uuid=\(activeCallUUID!)")
                handleIncomingVoIPPush(payload: dictionaryPayload)
            } else {
                print("CometChatPushNotifications: [VoIP] Branch: ignoring cleanup push '\(callAction)' (no active call)")
            }
        } else {
            print("CometChatPushNotifications: [VoIP] Branch: non-call push type '\(pushType)', ignoring")
        }

        completion()
    }
}

// MARK: - End CallKit Session

extension CometChatPushNotifications {

    /// Ends the active CallKit session and cleans up call state.
    ///
    /// Call this from the host app when the call ends to ensure proper cleanup.
    /// This method is safe to call multiple times — subsequent calls are no-ops.
    public func endCallKitSession() {
        guard !isCleaningUp else {
            print("CometChatPushNotifications: [VoIP] endCallKitSession skipped — already cleaning up")
            return
        }
        isCleaningUp = true

        print("CometChatPushNotifications: [VoIP] endCallKitSession called — hasUUID=\(activeCallUUID != nil), hasActiveCall=\(activeCall != nil)")

        dismissForegroundIncomingCallView()

        // If there's a CallKit UUID, report to CallKit
        if let uuid = activeCallUUID {
            provider?.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
            print("CometChatPushNotifications: [VoIP] Reported call end to CallKit")
        }

        // Always clear the state
        activeCallUUID = nil
        activeCall = nil
        currentCallMuteState = false
        isCleaningUp = false
        print("CometChatPushNotifications: [VoIP] Call state cleared")
    }

    /// Clears the active call state without ending CallKit session.
    ///
    /// **DEPRECATED:** Use `endCallKitSession()` instead, which handles both scenarios.
    @available(*, deprecated, message: "Use endCallKitSession() instead")
    public func clearActiveCall() {
        print("CometChatPushNotifications: [VoIP] clearActiveCall called (deprecated) — use endCallKitSession() instead")
        endCallKitSession()
    }

    /// Syncs the call's mute state to BOTH the Calls SDK session and the native
    /// CallKit screen.
    ///
    /// Call this from your in-call UI's mute button. When the call is being shown by
    /// CallKit, this requests a `CXSetMutedCallAction` so the native screen's mute
    /// button reflects the change (which in turn mutes the Calls SDK audio). When
    /// there's no CallKit call (in-app flow), the Calls SDK audio is muted directly.
    public func setCallMuted(_ muted: Bool) {
        guard let uuid = activeCallUUID else {
            guard currentCallMuteState != muted else { return }
            currentCallMuteState = muted
            applyMuteToCallsSession(muted)
            print("CometChatPushNotifications: [VoIP] setCallMuted(\(muted)) — no CallKit call, muted Calls SDK directly")
            return
        }

        let action = CXSetMutedCallAction(call: uuid, muted: muted)
        callController.request(CXTransaction(action: action)) { [weak self] error in
            if let error = error {
                print("CometChatPushNotifications: [VoIP] setCallMuted(\(muted)) CallKit transaction failed — \(error.localizedDescription)")
                // Still mute the SDK so the user's intent is honored.
                self?.currentCallMuteState = muted
                self?.applyMuteToCallsSession(muted)
            } else {
                print("CometChatPushNotifications: [VoIP] setCallMuted(\(muted)) — CallKit + Calls SDK synced")
            }
        }
    }

    /// Mutes/unmutes the active Calls SDK session audio.
    func applyMuteToCallsSession(_ muted: Bool) {
        guard CallSession.shared.isCallSessionActive() else {
            print("CometChatPushNotifications: [VoIP] applyMuteToCallsSession(\(muted)) skipped — no active session")
            return
        }
        if muted {
            CallSession.shared.muteAudio()
        } else {
            CallSession.shared.unmuteAudio()
        }
    }

    /// Ends the active call completely — WebRTC session + CallKit + state cleanup.
    ///
    /// This is the recommended single method for the host app to call when ending a call.
    /// Safe to call multiple times — uses internal guards to prevent double cleanup.
    public func endActiveCall() {
        guard !isCleaningUp else {
            print("CometChatPushNotifications: [VoIP] endActiveCall skipped — already cleaning up")
            return
        }
        print("CometChatPushNotifications: [VoIP] endActiveCall called")
        safeEndSession()
        endCallKitSession()
    }
}

// MARK: - Foreground Incoming Call UI

extension CometChatPushNotifications {

    /// Dismisses the in-app incoming call view if it's on screen (caller cancelled,
    /// call timed out, or the call was answered/ended elsewhere).
    func dismissForegroundIncomingCallView() {
        DispatchQueue.main.async { [weak self] in
            guard let view = self?.foregroundIncomingCallView else { return }
            view.stopRingtone()
            view.removeFromSuperview()
            self?.foregroundIncomingCallView = nil
            print("CometChatPushNotifications: [VoIP] Dismissed in-app incoming call view")
        }
    }

    /// Present the custom incoming call UI for foreground scenarios
    private func presentForegroundIncomingCall(call: Call) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }

            let incomingCallView = CometChatIncomingCallView()
            self.foregroundIncomingCallView = incomingCallView
            incomingCallView.translatesAutoresizingMaskIntoConstraints = false

            if let customStyle = self.config?.incomingCallStyle {
                incomingCallView.style = customStyle
            }

            incomingCallView.configure(with: call)

            // Handle accept
            incomingCallView.onAccept = { [weak self] acceptedCall in
                guard let self = self, let sessionId = acceptedCall.sessionID else { return }
                print("CometChatPushNotifications: [VoIP] User accepted call via custom UI — sessionId=\(sessionId)")

                CometChat.acceptCall(sessionID: sessionId, onSuccess: { [weak self] _ in
                    print("CometChatPushNotifications: [VoIP] acceptCall succeeded — presenting call screen")
                    // The call is now ongoing — required so a later End action is
                    // classified as endCall, not rejectCall.
                    self?.activeCall?.callStatus = .ongoing
                    DispatchQueue.main.async {
                        incomingCallView.removeFromSuperview()
                        self?.foregroundIncomingCallView = nil
                        // NOTE: Call is already accepted. Delegate should NOT call acceptCall again.
                        // Delegate should directly generate token and start session.
                        self?.presentCallWhenReady(call: acceptedCall, sessionId: sessionId)
                    }
                }, onError: { [weak self] error in
                    print("CometChatPushNotifications: [VoIP] acceptCall failed — \(error?.errorDescription ?? "unknown error")")
                    self?.safeEndSession()
                    DispatchQueue.main.async {
                        incomingCallView.removeFromSuperview()
                        self?.foregroundIncomingCallView = nil
                    }
                })
            }

            // Handle reject
            incomingCallView.onReject = { [weak self] rejectedCall in
                guard let self = self, let sessionId = rejectedCall.sessionID else { return }
                print("CometChatPushNotifications: [VoIP] User rejected call via custom UI — sessionId=\(sessionId)")

                CometChat.rejectCall(
                    sessionID: sessionId,
                    status: .rejected,
                    onSuccess: { [weak self] _ in
                        print("CometChatPushNotifications: [VoIP] Call rejected successfully")
                        self?.safeEndSession()
                        DispatchQueue.main.async {
                            incomingCallView.removeFromSuperview()
                            self?.foregroundIncomingCallView = nil
                        }
                    },
                    onError: { [weak self] error in
                        print("CometChatPushNotifications: [VoIP] Failed to reject call — \(error?.errorDescription ?? "unknown error")")
                        self?.safeEndSession()
                        DispatchQueue.main.async {
                            incomingCallView.removeFromSuperview()
                            self?.foregroundIncomingCallView = nil
                        }
                    }
                )
                self.activeCall = nil
            }

            // Add to window
            if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
               let window = windowScene.windows.first {
                window.addSubview(incomingCallView)
                NSLayoutConstraint.activate([
                    incomingCallView.topAnchor.constraint(equalTo: window.topAnchor),
                    incomingCallView.leadingAnchor.constraint(equalTo: window.leadingAnchor),
                    incomingCallView.trailingAnchor.constraint(equalTo: window.trailingAnchor),
                    incomingCallView.bottomAnchor.constraint(equalTo: window.bottomAnchor),
                ])

                incomingCallView.alpha = 0
                UIView.animate(withDuration: 0.3) {
                    incomingCallView.alpha = 1
                }
            }
        }
    }
}

// MARK: - Incoming VoIP Call Handling

extension CometChatPushNotifications {

    public func handleIncomingVoIPPush(payload: [AnyHashable: Any]) {
        let sender = payload["sender"] as? String ?? ""
        let senderName = payload["senderName"] as? String ?? "Unknown"
        let callAction = payload["callAction"] as? String ?? ""
        let receiver = payload["receiver"] as? String ?? ""
        let type = payload["type"] as? String ?? ""
        let callType = payload["callType"] as? String ?? ""
        let sessionId = payload["sessionId"] as? String ?? ""
        let senderAvatar = payload["senderAvatar"] as? String

        print("CometChatPushNotifications: [VoIP] handleIncomingVoIPPush — action=\(callAction), session=\(sessionId), sender=\(sender), hasActiveCall=\(activeCall != nil)")

        guard type == "call" else {
            print("CometChatPushNotifications: [VoIP] Ignoring — type is '\(type)', not 'call'")
            return
        }

        switch callAction {
        case "initiated":
            print("CometChatPushNotifications: [VoIP] Case: initiated")

            if activeCall != nil {
                // The same call may already be ringing (delivered via WebSocket before
                // the VoIP push, or a duplicate push) — never busy-reject our own session.
                if activeCall?.sessionID == sessionId {
                    print("CometChatPushNotifications: [VoIP] Session \(sessionId) already ringing — ignoring duplicate delivery")
                    return
                }
                print("CometChatPushNotifications: [VoIP] Already on a call — rejecting with busy")
                CometChat.rejectCall(
                    sessionID: sessionId,
                    status: .busy,
                    onSuccess: { _ in
                        print("CometChatPushNotifications: [VoIP] Rejected incoming call (busy) successfully")
                    },
                    onError: { error in
                        print("CometChatPushNotifications: [VoIP] Failed to reject call (busy) — \(error?.errorDescription ?? "unknown error")")
                    }
                )
                return
            }

            let callTypeValue: CometChat.CallType = callType == "video" ? .video : .audio
            let receiverType: CometChat.ReceiverType = (payload["receiverType"] as? String == "group") ? .group : .user

            let call = Call(receiverId: receiver, callType: callTypeValue, receiverType: receiverType)
            call.callType = callTypeValue
            call.sessionID = sessionId
            call.callStatus = .initiated
            call.callInitiator = User(uid: sender, name: senderName)
            if let avatar = senderAvatar {
                (call.callInitiator as? User)?.avatar = avatar
            }
            call.callReceiver = User(uid: receiver, name: receiver)

            activeCall = call

            // ✅ FIX: Reset the session guard for the new call.
            // This allows safeEndSession() to call endSession() exactly once for this new call.
            hasEndedCurrentSession = false
            currentCallMuteState = false

            startRinging(call: call, callerName: senderName, isVideo: callType == "video")

        case "unanswered":
            print("CometChatPushNotifications: [VoIP] Case: unanswered — hasUUID=\(activeCallUUID != nil)")
            dismissForegroundIncomingCallView()
            if let uuid = activeCallUUID {
                provider?.reportCall(with: uuid, endedAt: nil, reason: .unanswered)
            }
            scheduleMissedCallNotification(callerName: senderName, sessionId: sessionId, senderAvatar: senderAvatar, payload: payload)
            notifyCallMissed(reason: .unanswered, payload: payload)
            activeCallUUID = nil
            activeCall = nil

        case "rejected":
            print("CometChatPushNotifications: [VoIP] Case: rejected — hasUUID=\(activeCallUUID != nil)")
            dismissForegroundIncomingCallView()
            if let uuid = activeCallUUID {
                provider?.reportCall(with: uuid, endedAt: nil, reason: .unanswered)
            }
            activeCallUUID = nil
            activeCall = nil

        case "busy":
            print("CometChatPushNotifications: [VoIP] Case: busy — hasUUID=\(activeCallUUID != nil)")
            dismissForegroundIncomingCallView()
            if let uuid = activeCallUUID {
                provider?.reportCall(with: uuid, endedAt: nil, reason: .unanswered)
            }
            activeCallUUID = nil
            activeCall = nil

        case "cancelled":
            print("CometChatPushNotifications: [VoIP] Case: cancelled — hasUUID=\(activeCallUUID != nil)")
            dismissForegroundIncomingCallView()
            if let uuid = activeCallUUID {
                provider?.reportCall(with: uuid, endedAt: nil, reason: .failed)
            }
            scheduleMissedCallNotification(callerName: senderName, sessionId: sessionId, senderAvatar: senderAvatar, payload: payload)
            notifyCallMissed(reason: .cancelled, payload: payload)
            activeCallUUID = nil
            activeCall = nil

        case "ended":
            print("CometChatPushNotifications: [VoIP] Case: ended — hasUUID=\(activeCallUUID != nil)")
            dismissForegroundIncomingCallView()
            if let uuid = activeCallUUID {
                provider?.reportCall(with: uuid, endedAt: nil, reason: .remoteEnded)
            }
            activeCallUUID = nil
            activeCall = nil

        case "ongoing":
            print("CometChatPushNotifications: [VoIP] Case: ongoing — no action")
            break

        default:
            print("CometChatPushNotifications: [VoIP] Case: unknown '\(callAction)' — hasUUID=\(activeCallUUID != nil)")
            if let uuid = activeCallUUID {
                provider?.reportCall(with: uuid, endedAt: nil, reason: .remoteEnded)
            }
            activeCallUUID = nil
            activeCall = nil
        }
    }
}

// MARK: - Ringing (shared by VoIP-push and WebSocket delivery)

extension CometChatPushNotifications {

    /// Rings an incoming call: in-app UI when the app is active (respecting
    /// `showInAppVoIP`), CallKit otherwise. `activeCall` must already be set.
    ///
    /// Runs synchronously when already on the main thread — PushKit requires
    /// `reportNewIncomingCall` before its completion handler returns, and the
    /// PKPushRegistry is configured with the main queue.
    func startRinging(call: Call, callerName: String, isVideo: Bool) {
        if Thread.isMainThread {
            ringNow(call: call, callerName: callerName, isVideo: isVideo)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.ringNow(call: call, callerName: callerName, isVideo: isVideo)
            }
        }
    }

    private func ringNow(call: Call, callerName: String, isVideo: Bool) {
            let isActive = UIApplication.shared.applicationState == .active
            let presentation = config?.foregroundCallPresentation ?? .callKit

            if isActive && presentation == .none {
                print("CometChatPushNotifications: [VoIP] App is active and foregroundCallPresentation is .none — host app handles the call")
                self.activeCall = nil
                return
            }

            if isActive && presentation == .inApp {
                print("CometChatPushNotifications: [VoIP] App is active — presenting in-app incoming call UI")
                self.presentForegroundIncomingCall(call: call)
            } else {
                print("CometChatPushNotifications: [VoIP] Ringing via CallKit (\(isActive ? "foreground" : "background"))")

                let uuid = UUID()
                self.activeCallUUID = uuid

                let providerConfig = self.makeProviderConfiguration()
                let cxProvider = CXProvider(configuration: providerConfig)
                cxProvider.setDelegate(self, queue: nil)
                self.provider = cxProvider

                let update = CXCallUpdate()
                update.localizedCallerName = callerName
                update.hasVideo = isVideo
                update.supportsGrouping = false
                update.supportsUngrouping = false

                cxProvider.reportNewIncomingCall(with: uuid, update: update) { error in
                    if let error = error {
                        print("CometChatPushNotifications: [VoIP] CallKit reportNewIncomingCall failed — \(error.localizedDescription)")
                        self.activeCallUUID = nil
                        self.activeCall = nil
                    } else {
                        print("CometChatPushNotifications: [VoIP] CallKit reportNewIncomingCall succeeded")
                    }
                }
            }
    }
}

// MARK: - CXProviderDelegate

extension CometChatPushNotifications: CXProviderDelegate {

    public func providerDidReset(_ provider: CXProvider) {
        print("CometChatPushNotifications: [VoIP] providerDidReset — hasUUID=\(activeCallUUID != nil)")
        if let uuid = activeCallUUID {
            provider.reportCall(with: uuid, endedAt: nil, reason: .unanswered)
        }
        safeEndSession()
        activeCallUUID = nil
        activeCall = nil
    }

    public func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        let sessionId = activeCall?.sessionID ?? "nil"
        print("CometChatPushNotifications: [VoIP] Answer action — sessionId=\(sessionId), hasActiveCall=\(activeCall != nil)")

        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.playAndRecord, options: [.mixWithOthers, .allowBluetooth, .defaultToSpeaker])
            try audioSession.setActive(true)
            print("CometChatPushNotifications: [VoIP] Audio session configured")
        } catch {
            print("CometChatPushNotifications: [VoIP] Audio session configuration failed — \(error.localizedDescription)")
        }

        if let call = activeCall, let sid = call.sessionID {
            print("CometChatPushNotifications: [VoIP] Calling CometChat.acceptCall — sessionId=\(sid)")

            CometChat.acceptCall(sessionID: sid, onSuccess: { [weak self] acceptedCall in
                print("CometChatPushNotifications: [VoIP] acceptCall succeeded — presenting call screen")
                // The call is now ongoing — required so a later End action is
                // classified as endCall, not rejectCall.
                self?.activeCall?.callStatus = .ongoing
                DispatchQueue.main.async {
                    // ✅ Call is ALREADY accepted on the server at this point.
                    // The delegate should NOT call CometChat.acceptCall() again.
                    // The delegate should directly generate a call token and start the WebRTC session.
                    self?.presentCallWhenReady(call: call, sessionId: sid)
                }
            }, onError: { [weak self] error in
                print("CometChatPushNotifications: [VoIP] acceptCall failed — \(error?.errorDescription ?? "unknown error")")
                self?.safeEndSession()
                self?.endCallKitSession()
            })
        } else {
            print("CometChatPushNotifications: [VoIP] Answer action — no activeCall or sessionID, skipping")
        }

        action.fulfill()
    }

    public func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        print("CometChatPushNotifications: [VoIP] ⛔️ End action from native screen — hasActiveCall=\(activeCall != nil), sessionActive(new-flow)=\(CallSession.shared.isCallSessionActive())")
        if let call = activeCall, let sid = call.sessionID {
            let activeSDKCall = CometChat.getActiveCall()
            // The call was answered if we marked it ongoing on accept, or if the chat
            // SDK reports it as the active call. Answered → endCall; unanswered → rejectCall.
            let isAnswered = call.callStatus == .ongoing || activeSDKCall?.sessionID == sid
            let isReject = !isAnswered

            print("CometChatPushNotifications: [VoIP] End action — sessionId=\(sid), localStatus=\(call.callStatus.rawValue), isReject=\(isReject), serverActiveCall=\(activeSDKCall?.sessionID ?? "nil")")

            if isReject {
                // Rejecting incoming call (user declined from CallKit UI)
                // WebRTC never started, so we need to end the session
                CometChat.rejectCall(
                    sessionID: sid,
                    status: .rejected,
                    onSuccess: { [weak self] _ in
                        print("CometChatPushNotifications: [VoIP] Call rejected successfully")
                        self?.safeEndSession()
                        self?.endCallKitSession()
                    },
                    onError: { [weak self] error in
                        print("CometChatPushNotifications: [VoIP] Failed to reject call — \(error?.errorDescription ?? "unknown error")")
                        self?.safeEndSession()
                        self?.endCallKitSession()
                    }
                )
            } else {
                // Ending an active call from the native CallKit screen: end it on the
                // server, leave the local Calls SDK session (safeEndSession inside
                // finalizeCleanup — guarded, so it's a no-op if the in-call UI already
                // ended it), and fire onCallCleanupComplete so the host dismisses its
                // ongoing-call screen.
                performFullCallCleanup()
            }
        } else {
            print("CometChatPushNotifications: [VoIP] End action — no activeCall, just cleaning up")
            endCallKitSession()
        }

        action.fulfill()
    }

    public func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        print("CometChatPushNotifications: [VoIP] Mute action from CallKit — isMuted=\(action.isMuted)")
        if currentCallMuteState != action.isMuted {
            currentCallMuteState = action.isMuted
            // Keep the Calls SDK session in sync with the native CallKit mute button.
            applyMuteToCallsSession(action.isMuted)
            // Let the host update the mute button in its own call UI.
            DispatchQueue.main.async { [weak self] in
                self?.delegate?.onCallMuteStateChanged(isMuted: action.isMuted)
            }
        }
        action.fulfill()
    }
}

// MARK: - CXProviderConfiguration

extension CometChatPushNotifications {

    func makeProviderConfiguration() -> CXProviderConfiguration {
        let providerConfig = CXProviderConfiguration()
        providerConfig.supportsVideo = true
        providerConfig.maximumCallsPerCallGroup = 1
        providerConfig.includesCallsInRecents = true

        if let iconName = config?.callkitIconName,
           let iconImage = UIImage(named: iconName) {
            providerConfig.iconTemplateImageData = iconImage.pngData()
        }

        if let ringtoneName = config?.callkitRingtoneName {
            providerConfig.ringtoneSound = ringtoneName
        }

        return providerConfig
    }
}

// MARK: - CometChatCallDelegate

extension CometChatPushNotifications: CometChatCallDelegate {

    public func onIncomingCallReceived(incomingCall: Call?, error: CometChatException?) {
        // Calls normally ring via VoIP push, but the WebSocket can deliver first
        // (foreground with a live socket) or be the ONLY delivery path (simulators
        // never receive real VoIP pushes). Ring here too; both paths dedupe by sessionID.
        guard error == nil, let call = incomingCall, let sessionId = call.sessionID else {
            print("CometChatPushNotifications: [VoIP] onIncomingCallReceived — no call/error: \(error?.errorDescription ?? "nil call")")
            return
        }

        if activeCall?.sessionID == sessionId {
            print("CometChatPushNotifications: [VoIP] onIncomingCallReceived — session \(sessionId) already ringing via VoIP push")
            return
        }

        if activeCall != nil {
            print("CometChatPushNotifications: [VoIP] onIncomingCallReceived — already on another call, rejecting \(sessionId) as busy")
            CometChat.rejectCall(sessionID: sessionId, status: .busy, onSuccess: { _ in }, onError: { _ in })
            return
        }

        print("CometChatPushNotifications: [VoIP] onIncomingCallReceived — ringing call from WebSocket (sessionId=\(sessionId))")
        activeCall = call
        hasEndedCurrentSession = false

        let callerName = (call.callInitiator as? User)?.name ?? "Unknown"
        startRinging(call: call, callerName: callerName, isVideo: call.callType == .video)
    }

    public func onOutgoingCallAccepted(acceptedCall: Call?, error: CometChatException?) {
        print("CometChatPushNotifications: [VoIP] onOutgoingCallAccepted")
        if let call = acceptedCall {
            delegate?.onOutgoingCallAccepted(call: call)
        }
    }

    public func onOutgoingCallRejected(rejectedCall: Call?, error: CometChatException?) {
        print("CometChatPushNotifications: [VoIP] onOutgoingCallRejected")
        if let call = rejectedCall {
            delegate?.onOutgoingCallRejected(call: call)
        }
    }

    public func onIncomingCallCancelled(canceledCall: Call?, error: CometChatException?) {
        print("CometChatPushNotifications: [VoIP] onIncomingCallCancelled")
        dismissForegroundIncomingCallView()
        endCallKitSession()
        if let call = canceledCall {
            delegate?.onIncomingCallCancelled(call: call)
        }
    }

    public func onCallEndedMessageReceived(endedCall: Call?, error: CometChatException?) {
        print("CometChatPushNotifications: [VoIP] onCallEndedMessageReceived — hasUUID=\(activeCallUUID != nil)")
        dismissForegroundIncomingCallView()

        if activeCallUUID == nil {
            safeEndSession()
            activeCall = nil
            deactivateAudioSession()
            DispatchQueue.main.async { [weak self] in
                self?.delegate?.onCallCleanupComplete()
            }
            return
        }

        guard let uuid = activeCallUUID else { return }

        // End the WebRTC session safely (only once)
        safeEndSession()

        // Tell CallKit the call is over
        provider?.reportCall(with: uuid, endedAt: Date(), reason: .remoteEnded)
        print("CometChatPushNotifications: [VoIP] CallKit call ended via onCallEndedMessageReceived")

        activeCallUUID = nil
        activeCall = nil
        deactivateAudioSession()

        DispatchQueue.main.async { [weak self] in
            self?.delegate?.onCallCleanupComplete()
        }
    }
}

// MARK: - CallsEventsDelegate (Calls SDK in-call events → CallKit sync)

extension CometChatPushNotifications: CallsEventsDelegate {

    /// Fired by the Calls SDK when a user in the session is muted — including the
    /// local user muting themselves from the in-call UI. Mirrors the state onto the
    /// native CallKit screen so both mute buttons always agree.
    public func onUserMuted(rtcMutedUser: RTCMutedUser) {
        guard let myUid = CometChat.getLoggedInUser()?.uid,
              rtcMutedUser.muted.uid == myUid else { return }
        syncCallKitMuteState(true)
    }

    /// The user pressed End inside the in-call UI — end the call on the server and
    /// clear the native CallKit call so it doesn't keep running in the background.
    public func onCallEndButtonPressed() {
        print("CometChatPushNotifications: [VoIP] onCallEndButtonPressed — ending call + CallKit session")
        performFullCallCleanup()
    }

    /// The call session ended (any reason) — make sure no native CallKit call lingers.
    public func onCallEnded() {
        print("CometChatPushNotifications: [VoIP] onCallEnded — clearing CallKit session")
        endCallKitSession()
    }
}

// MARK: - MediaEventsListener (mute/unmute from the in-call UI → CallKit sync)

extension CometChatPushNotifications: MediaEventsListener {

    public func onAudioMuted() {
        print("CometChatPushNotifications: [VoIP] Calls SDK audio muted")
        syncCallKitMuteState(true)
    }

    public func onAudioUnMuted() {
        print("CometChatPushNotifications: [VoIP] Calls SDK audio unmuted")
        syncCallKitMuteState(false)
    }

    /// Reflects a Calls-SDK-side mute change onto the native CallKit screen.
    /// Loop-safe: skips when the state is already in sync (which is also the case
    /// when the change originated FROM CallKit).
    func syncCallKitMuteState(_ muted: Bool) {
        guard currentCallMuteState != muted else { return }
        currentCallMuteState = muted
        DispatchQueue.main.async { [weak self] in
            self?.delegate?.onCallMuteStateChanged(isMuted: muted)
        }
        guard let uuid = activeCallUUID else { return }
        print("CometChatPushNotifications: [VoIP] Syncing native CallKit mute state → \(muted)")
        let action = CXSetMutedCallAction(call: uuid, muted: muted)
        callController.request(CXTransaction(action: action)) { error in
            if let error = error {
                print("CometChatPushNotifications: [VoIP] CallKit mute sync failed — \(error.localizedDescription)")
            }
        }
    }
}

// MARK: - Missed Call Notification

extension CometChatPushNotifications {

    /// Notifies the delegate that an incoming call was missed. Uses the tracked
    /// `activeCall` when available, otherwise reconstructs the call from the payload
    /// (e.g. when the miss arrives after the app was relaunched).
    func notifyCallMissed(reason: CometChatMissedCallReason, payload: [AnyHashable: Any]) {
        let missedCall: Call
        if let call = activeCall {
            missedCall = call
        } else {
            let callTypeValue: CometChat.CallType = (payload["callType"] as? String == "video") ? .video : .audio
            let receiverType: CometChat.ReceiverType = (payload["receiverType"] as? String == "group") ? .group : .user
            let receiver = payload["receiver"] as? String ?? ""
            let call = Call(receiverId: receiver, callType: callTypeValue, receiverType: receiverType)
            call.sessionID = payload["sessionId"] as? String
            let initiator = User(
                uid: payload["sender"] as? String ?? "",
                name: payload["senderName"] as? String ?? "Unknown"
            )
            if let avatar = payload["senderAvatar"] as? String {
                initiator.avatar = avatar
            }
            call.callInitiator = initiator
            missedCall = call
        }

        DispatchQueue.main.async { [weak self] in
            self?.delegate?.onCallMissed(call: missedCall, reason: reason)
        }
    }

    func scheduleMissedCallNotification(callerName: String, sessionId: String, senderAvatar: String?, payload: [AnyHashable: Any] = [:]) {
        print("CometChatPushNotifications: [VoIP] Scheduling missed call notification — caller=\(callerName), session=\(sessionId)")

        let content = UNMutableNotificationContent()
        content.title = callerName
        content.body = "Missed call"
        content.sound = .default
        // Carry the call payload so tapping the missed-call notification navigates
        // back to the caller's chat via the standard tap handler.
        if !payload.isEmpty {
            content.userInfo = payload
        }

        let deliverNotification: (UNMutableNotificationContent) -> Void = { content in
            let request = UNNotificationRequest(
                identifier: sessionId,
                content: content,
                trigger: nil
            )
            UNUserNotificationCenter.current().add(request) { error in
                if let error = error {
                    print("CometChatPushNotifications: [VoIP] Failed to schedule missed call notification — \(error.localizedDescription)")
                } else {
                    print("CometChatPushNotifications: [VoIP] Missed call notification scheduled")
                }
            }
        }

        // Best-effort avatar attachment; the notification is delivered either way.
        guard let avatarString = senderAvatar, let avatarURL = URL(string: avatarString) else {
            deliverNotification(content)
            return
        }

        let task = URLSession.shared.downloadTask(with: avatarURL) { localURL, _, error in
            if let localURL = localURL, error == nil {
                do {
                    var fileName = avatarURL.lastPathComponent
                    if fileName.isEmpty { fileName = "avatar.png" }
                    if (fileName as NSString).pathExtension.isEmpty { fileName += ".png" }
                    let destURL = FileManager.default.temporaryDirectory
                        .appendingPathComponent("\(UUID().uuidString)-\(fileName)")
                    try FileManager.default.moveItem(at: localURL, to: destURL)
                    let attachment = try UNNotificationAttachment(identifier: "cometchat-avatar", url: destURL, options: nil)
                    content.attachments = [attachment]
                } catch {}
            }
            deliverNotification(content)
        }
        task.resume()
    }
}

#endif // canImport(CometChatCallsSDK)
