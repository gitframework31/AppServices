import Foundation
import FirebaseCore
import FirebaseAnalytics
import FirebaseMessaging

@globalActor
public actor FirebaseActor {
    public static let shared = FirebaseActor()
    private init() {}
}

@FirebaseActor
public final class FirebaseService {
    public static let shared = FirebaseService()
    
    private var internal_fcmToken: String?
    private var userId: String = ""
    private var messagingDelegate: FirebaseMessagingDelegate!
    // On the main actor, where the Firebase calls run: `configure(id:)` cannot apply an older value after a change.
    @MainActor private var doNotSellOrShare = false
    @MainActor private var adConsent: (isAdUserDataGranted: Bool, isAdPersonalizationGranted: Bool)?
    
    public var fcmToken: String? {
        internal_fcmToken
    }
    
    private init() {}
    
    public func configure(id: String) async {
        userId = id
        
        // Create delegate on MainActor
        let delegate = await FirebaseMessagingDelegate()
        messagingDelegate = delegate
        
        await MainActor.run {
            FirebaseApp.configure()
            // Before `Firebase Init`, so the event goes with this consent.
            applyConsent()
            Analytics.logEvent("Firebase Init", parameters: nil)
            Analytics.setUserID(id)
            Messaging.messaging().delegate = delegate
        }
    }
    
    @MainActor package func setDoNotSellOrShare(_ isOn: Bool) {
        doNotSellOrShare = isOn
        if FirebaseApp.app() != nil {
            applyConsent()
        }
    }
    
    @MainActor package func setAdConsent(isAdUserDataGranted: Bool, isAdPersonalizationGranted: Bool) {
        adConsent = (isAdUserDataGranted, isAdPersonalizationGranted)
        if FirebaseApp.app() != nil {
            applyConsent()
        }
    }
    
    @MainActor private func applyConsent() {
        func status(_ isGranted: Bool) -> ConsentStatus { isGranted ? .granted : .denied }
        let isSharingAllowed = !doNotSellOrShare
        Analytics.setConsent([
            .adStorage: status(isSharingAllowed),
            .adUserData: status(isSharingAllowed && (adConsent?.isAdUserDataGranted ?? true)),
            .adPersonalization: status(isSharingAllowed && (adConsent?.isAdPersonalizationGranted ?? true)),
            .analyticsStorage: .granted
        ])
    }
    
    public func registerForRemoteNotifications(deviceToken: Data) async {
        await MainActor.run {
            Messaging.messaging().apnsToken = deviceToken
        }
    }
    
    func handleFCMToken(_ token: String) {
        internal_fcmToken = token
        
        let userId = self.userId
        
        Task { @MainActor in
            NotificationCenter.default.post(
                name: NSNotification.Name("FCMTokenUpdated"),
                object: nil,
                userInfo: ["token": token, "userId": userId]
            )
        }
    }
}

@MainActor
private final class FirebaseMessagingDelegate: NSObject, @preconcurrency MessagingDelegate {
    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        guard let token = fcmToken else { return }
        
        Task { @FirebaseActor in
            FirebaseService.shared.handleFCMToken(token)
        }
    }
}
