//
//  CometChatIncomingCallView.swift
//  CometChatPushNotifications
//
//  Created by CometChat on 13/04/26.
//

#if canImport(CometChatCallsSDK)

import UIKit
import CometChatSDK
import CometChatCallsSDK
import AVFoundation
import AudioToolbox

/// A customizable incoming call screen UI component for foreground call scenarios.
/// This is shown when the app is in the foreground and a call arrives.
/// For background/killed app scenarios, CallKit provides the system UI.
public class CometChatIncomingCallView: UIView {
    
    // MARK: - Public Properties
    
    /// The call object being displayed
    public private(set) var call: Call?
    
    /// Callback when user accepts the call
    public var onAccept: ((Call) -> Void)?
    
    /// Callback when user rejects the call
    public var onReject: ((Call) -> Void)?
    
    /// Styling configuration
    public var style: CometChatIncomingCallStyle = CometChatIncomingCallStyle() {
        didSet { applyStyle() }
    }
    
    // MARK: - UI Components
    
    private let containerView = UIView()
    private let avatarImageView = UIImageView()
    private let callerNameLabel = UILabel()
    private let callTypeLabel = UILabel()
    private let statusLabel = UILabel()
    
    private let acceptButton = UIButton(type: .system)
    private let rejectButton = UIButton(type: .system)
    
    private let acceptIconView = UIImageView()
    private let rejectIconView = UIImageView()
    
    // MARK: - Audio Player
    
    private var audioPlayer: AVAudioPlayer?
    
    // MARK: - Init
    
    public override init(frame: CGRect) {
        super.init(frame: frame)
        setupUI()
        applyStyle()
    }
    
    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
        applyStyle()
    }
    
    deinit {
        stopRingtone()
    }
    
    // MARK: - Setup
    
    private func setupUI() {
        backgroundColor = UIColor.black.withAlphaComponent(0.95)
        
        // Container
        containerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(containerView)
        
        // Avatar
        avatarImageView.translatesAutoresizingMaskIntoConstraints = false
        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.clipsToBounds = true
        avatarImageView.layer.cornerRadius = 80
        containerView.addSubview(avatarImageView)
        
        // Caller Name
        callerNameLabel.translatesAutoresizingMaskIntoConstraints = false
        callerNameLabel.font = .systemFont(ofSize: 28, weight: .semibold)
        callerNameLabel.textColor = .white
        callerNameLabel.textAlignment = .center
        callerNameLabel.numberOfLines = 2
        containerView.addSubview(callerNameLabel)
        
        // Call Type
        callTypeLabel.translatesAutoresizingMaskIntoConstraints = false
        callTypeLabel.font = .systemFont(ofSize: 16, weight: .regular)
        callTypeLabel.textColor = .white.withAlphaComponent(0.8)
        callTypeLabel.textAlignment = .center
        containerView.addSubview(callTypeLabel)
        
        // Status
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .systemFont(ofSize: 14, weight: .regular)
        statusLabel.textColor = .white.withAlphaComponent(0.6)
        statusLabel.textAlignment = .center
        statusLabel.text = "Incoming call..."
        containerView.addSubview(statusLabel)
        
        // Accept Button
        acceptButton.translatesAutoresizingMaskIntoConstraints = false
        acceptButton.layer.cornerRadius = 35
        acceptButton.addTarget(self, action: #selector(acceptTapped), for: .touchUpInside)
        containerView.addSubview(acceptButton)
        
        // Reject Button
        rejectButton.translatesAutoresizingMaskIntoConstraints = false
        rejectButton.layer.cornerRadius = 35
        rejectButton.addTarget(self, action: #selector(rejectTapped), for: .touchUpInside)
        containerView.addSubview(rejectButton)
        
        // Accept Icon
        acceptIconView.translatesAutoresizingMaskIntoConstraints = false
        acceptIconView.contentMode = .scaleAspectFit
        acceptIconView.tintColor = .white
        acceptButton.addSubview(acceptIconView)
        
        // Reject Icon
        rejectIconView.translatesAutoresizingMaskIntoConstraints = false
        rejectIconView.contentMode = .scaleAspectFit
        rejectIconView.tintColor = .white
        rejectButton.addSubview(rejectIconView)
        
        // Layout
        NSLayoutConstraint.activate([
            // Container
            containerView.centerXAnchor.constraint(equalTo: centerXAnchor),
            containerView.centerYAnchor.constraint(equalTo: centerYAnchor),
            containerView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            containerView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            
            // Avatar
            avatarImageView.topAnchor.constraint(equalTo: containerView.topAnchor),
            avatarImageView.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
            avatarImageView.widthAnchor.constraint(equalToConstant: 160),
            avatarImageView.heightAnchor.constraint(equalToConstant: 160),
            
            // Caller Name
            callerNameLabel.topAnchor.constraint(equalTo: avatarImageView.bottomAnchor, constant: 24),
            callerNameLabel.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 20),
            callerNameLabel.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -20),
            
            // Call Type
            callTypeLabel.topAnchor.constraint(equalTo: callerNameLabel.bottomAnchor, constant: 8),
            callTypeLabel.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
            
            // Status
            statusLabel.topAnchor.constraint(equalTo: callTypeLabel.bottomAnchor, constant: 4),
            statusLabel.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
            
            // Buttons
            rejectButton.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 60),
            rejectButton.trailingAnchor.constraint(equalTo: containerView.centerXAnchor, constant: -30),
            rejectButton.widthAnchor.constraint(equalToConstant: 70),
            rejectButton.heightAnchor.constraint(equalToConstant: 70),
            rejectButton.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            
            acceptButton.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 60),
            acceptButton.leadingAnchor.constraint(equalTo: containerView.centerXAnchor, constant: 30),
            acceptButton.widthAnchor.constraint(equalToConstant: 70),
            acceptButton.heightAnchor.constraint(equalToConstant: 70),
            
            // Icons
            acceptIconView.centerXAnchor.constraint(equalTo: acceptButton.centerXAnchor),
            acceptIconView.centerYAnchor.constraint(equalTo: acceptButton.centerYAnchor),
            acceptIconView.widthAnchor.constraint(equalToConstant: 32),
            acceptIconView.heightAnchor.constraint(equalToConstant: 32),
            
            rejectIconView.centerXAnchor.constraint(equalTo: rejectButton.centerXAnchor),
            rejectIconView.centerYAnchor.constraint(equalTo: rejectButton.centerYAnchor),
            rejectIconView.widthAnchor.constraint(equalToConstant: 32),
            rejectIconView.heightAnchor.constraint(equalToConstant: 32),
        ])
    }
    
    private func applyStyle() {
        backgroundColor = style.backgroundColor
        
        callerNameLabel.font = style.callerNameFont
        callerNameLabel.textColor = style.callerNameColor
        
        callTypeLabel.font = style.callTypeFont
        callTypeLabel.textColor = style.callTypeColor
        
        statusLabel.font = style.statusFont
        statusLabel.textColor = style.statusColor
        
        acceptButton.backgroundColor = style.acceptButtonColor
        rejectButton.backgroundColor = style.rejectButtonColor
        
        // Set button icons
        if let acceptImage = style.acceptButtonIcon {
            acceptIconView.image = acceptImage
        } else {
            acceptIconView.image = createPhoneIcon(isAccept: true)
        }
        
        if let rejectImage = style.rejectButtonIcon {
            rejectIconView.image = rejectImage
        } else {
            rejectIconView.image = createPhoneIcon(isAccept: false)
        }
        
        avatarImageView.layer.borderWidth = style.avatarBorderWidth
        avatarImageView.layer.borderColor = style.avatarBorderColor.cgColor
    }
    
    // MARK: - Public Methods
    
    /// Configure the view with a call object
    public func configure(with call: Call) {
        self.call = call
        
        // Set caller name
        if let caller = call.callInitiator as? User {
            let displayName = caller.name ?? caller.uid ?? "Unknown"
            callerNameLabel.text = displayName
            
            // Load avatar
            if let avatarURL = caller.avatar, let url = URL(string: avatarURL) {
                loadAvatar(from: url)
            } else {
                avatarImageView.image = createPlaceholderAvatar(name: displayName)
            }
        } else {
            callerNameLabel.text = "Unknown Caller"
            avatarImageView.image = createPlaceholderAvatar(name: "?")
        }
        
        // Set call type
        let callTypeText = call.callType == .video ? "Video Call" : "Audio Call"
        callTypeLabel.text = callTypeText
        
        // Play ringtone
        if style.enableRingtone {
            playRingtone()
        }
    }
    
    /// Stop the ringtone manually
    public func stopRingtone() {
        audioPlayer?.stop()
        audioPlayer = nil
    }
    
    // MARK: - Actions
    
    @objc private func acceptTapped() {
        stopRingtone()
        
        // Haptic feedback
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        
        if let call = call {
            onAccept?(call)
        }
    }
    
    @objc private func rejectTapped() {
        stopRingtone()
        
        // Haptic feedback
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
        
        if let call = call {
            onReject?(call)
        }
    }
    
    // MARK: - Ringtone
    
    private func playRingtone() {
        guard style.enableRingtone else { return }
        
        // Configure audio session
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
            try AVAudioSession.sharedInstance().setActive(true)
            print("CometChatIncomingCallView: Audio session configured")
        } catch {
            print("CometChatIncomingCallView: Failed to configure audio session — \(error)")
        }
        
        // Try custom ringtone first
        if let customRingtone = style.customRingtoneName,
           let url = Bundle.main.url(forResource: customRingtone, withExtension: nil) {
            print("CometChatIncomingCallView: Playing custom ringtone: \(customRingtone)")
            playAudio(from: url)
        } else {
            // Try default ringtone
            if let url = Bundle.main.url(forResource: "ringtone", withExtension: "caf") {
                print("CometChatIncomingCallView: Playing default ringtone")
                playAudio(from: url)
            } else {
                // Use system sound as fallback
                print("CometChatIncomingCallView: No ringtone file found, using system vibration")
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            }
        }
    }
    
    private func playAudio(from url: URL) {
        do {
            audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer?.numberOfLoops = -1 // Loop indefinitely
            audioPlayer?.volume = 1.0
            let success = audioPlayer?.play() ?? false
            print("CometChatIncomingCallView: Ringtone playback \(success ? "started" : "failed")")
        } catch {
            print("CometChatIncomingCallView: Failed to play ringtone — \(error)")
            // Fallback to vibration
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        }
    }
    
    // MARK: - Icon Creation
    
    private func loadAvatar(from url: URL) {
        URLSession.shared.dataTask(with: url) { [weak self] data, response, error in
            guard let data = data, error == nil, let image = UIImage(data: data) else {
                return
            }
            DispatchQueue.main.async {
                self?.avatarImageView.image = image
            }
        }.resume()
    }
    
    private func createPlaceholderAvatar(name: String) -> UIImage {
        let size = CGSize(width: 160, height: 160)
        let renderer = UIGraphicsImageRenderer(size: size)
        
        return renderer.image { context in
            // Background
            style.avatarPlaceholderColor.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            
            // Initial
            let initial = String(name.prefix(1)).uppercased()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 64, weight: .semibold),
                .foregroundColor: UIColor.white
            ]
            let textSize = initial.size(withAttributes: attributes)
            let textRect = CGRect(
                x: (size.width - textSize.width) / 2,
                y: (size.height - textSize.height) / 2,
                width: textSize.width,
                height: textSize.height
            )
            initial.draw(in: textRect, withAttributes: attributes)
        }
    }
    
    // MARK: - Icon Creation
    
    private func createPhoneIcon(isAccept: Bool) -> UIImage {
        let size = CGSize(width: 32, height: 32)
        let renderer = UIGraphicsImageRenderer(size: size)
        
        return renderer.image { context in
            let path = UIBezierPath()
            
            if isAccept {
                // Phone icon (accept)
                path.move(to: CGPoint(x: 8, y: 24))
                path.addCurve(to: CGPoint(x: 12, y: 28), controlPoint1: CGPoint(x: 8, y: 26), controlPoint2: CGPoint(x: 10, y: 28))
                path.addLine(to: CGPoint(x: 20, y: 28))
                path.addCurve(to: CGPoint(x: 24, y: 24), controlPoint1: CGPoint(x: 22, y: 28), controlPoint2: CGPoint(x: 24, y: 26))
                path.addLine(to: CGPoint(x: 24, y: 8))
                path.addCurve(to: CGPoint(x: 20, y: 4), controlPoint1: CGPoint(x: 24, y: 6), controlPoint2: CGPoint(x: 22, y: 4))
                path.addLine(to: CGPoint(x: 12, y: 4))
                path.addCurve(to: CGPoint(x: 8, y: 8), controlPoint1: CGPoint(x: 10, y: 4), controlPoint2: CGPoint(x: 8, y: 6))
                path.close()
            } else {
                // Phone icon rotated (reject)
                path.move(to: CGPoint(x: 24, y: 8))
                path.addCurve(to: CGPoint(x: 20, y: 4), controlPoint1: CGPoint(x: 24, y: 6), controlPoint2: CGPoint(x: 22, y: 4))
                path.addLine(to: CGPoint(x: 12, y: 4))
                path.addCurve(to: CGPoint(x: 8, y: 8), controlPoint1: CGPoint(x: 10, y: 4), controlPoint2: CGPoint(x: 8, y: 6))
                path.addLine(to: CGPoint(x: 8, y: 24))
                path.addCurve(to: CGPoint(x: 12, y: 28), controlPoint1: CGPoint(x: 8, y: 26), controlPoint2: CGPoint(x: 10, y: 28))
                path.addLine(to: CGPoint(x: 20, y: 28))
                path.addCurve(to: CGPoint(x: 24, y: 24), controlPoint1: CGPoint(x: 22, y: 28), controlPoint2: CGPoint(x: 24, y: 26))
                path.close()
            }
            
            UIColor.white.setFill()
            path.fill()
        }.withRenderingMode(.alwaysTemplate)
    }
}

// MARK: - Styling

/// Styling configuration for CometChatIncomingCallView
public struct CometChatIncomingCallStyle {
    
    // Background
    public var backgroundColor: UIColor = UIColor.black.withAlphaComponent(0.95)
    
    // Caller Name
    public var callerNameFont: UIFont = .systemFont(ofSize: 28, weight: .semibold)
    public var callerNameColor: UIColor = .white
    
    // Call Type
    public var callTypeFont: UIFont = .systemFont(ofSize: 16, weight: .regular)
    public var callTypeColor: UIColor = .white.withAlphaComponent(0.8)
    
    // Status
    public var statusFont: UIFont = .systemFont(ofSize: 14, weight: .regular)
    public var statusColor: UIColor = .white.withAlphaComponent(0.6)
    
    // Buttons
    public var acceptButtonColor: UIColor = UIColor(red: 0.2, green: 0.78, blue: 0.35, alpha: 1.0) // Green
    public var rejectButtonColor: UIColor = UIColor(red: 0.96, green: 0.26, blue: 0.21, alpha: 1.0) // Red
    public var acceptButtonIcon: UIImage?
    public var rejectButtonIcon: UIImage?
    
    // Avatar
    public var avatarBorderWidth: CGFloat = 3
    public var avatarBorderColor: UIColor = .white.withAlphaComponent(0.3)
    public var avatarPlaceholderColor: UIColor = UIColor(red: 0.4, green: 0.4, blue: 0.5, alpha: 1.0)
    
    // Ringtone
    public var enableRingtone: Bool = true
    public var customRingtoneName: String? // e.g., "ringtone.caf"
    
    public init() {}
}

#endif
