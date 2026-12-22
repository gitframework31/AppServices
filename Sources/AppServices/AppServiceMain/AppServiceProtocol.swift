
import UIKit

#if !COCOAPODS
import SubscriptionService
import AppsflyerService
import AttributionService
import AmplitudeService
import SentryService
import AttestService
#endif
import AppTrackingTransparency

public protocol AppServiceProtocol {
    static var shared: AppServiceProtocol { get }
        
    static var uniqueUserID: String? { get async }
    static var sentry:SentryServicePublicProtocol { get }
    
    func getUserInfo() async -> UserInfo?
    func setUserInfo(_ newValue: UserInfo?) async
    
    static var appServicesStatus:[ServiceType: ServiceStatus] { get async }
    
    func startAppServices(_ application: UIApplication,
                     _ launchOptions: [UIApplication.LaunchOptionsKey: Any]?,
                     _ configuration: AppConfigurationProtocol) async -> AsyncStream<AppServiceResult>
    
    func application( _ app: UIApplication, _ url: URL, _ options: [UIApplication.OpenURLOptionsKey : Any] ) async -> Bool
    
    func application(_ application: UIApplication,
                     _ userActivity: NSUserActivity,
                     _ restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool
    
    func application(_ application: UIApplication,
                     _ deviceToken: Data)async
    
    func application(_ application: UIApplication,
                     _ userInfo: SendableUserInfo,
                     _ completionHandler: @escaping (UIBackgroundFetchResult) -> Void) async
    
    func handleATTPermission(_ status: ATTrackingManager.AuthorizationStatus) async
    func handleNoInternetAlertWasShown() async
    
    /// Applies a change of the user's CCPA choices made while the app is running; the launch value comes from
    /// `AppConfigurationProtocol.ccpaConsent`. Call it only after `startAppServices` has returned: an earlier call is
    /// ignored and stops a Debug build. With `xctest_skip_config` every call is ignored, without the stop.
    func setCCPAConsent(_ consent: CCPAConsent) async
    /// Applies the answers the user gives or changes on the app's ad consent screen (GDPR) while the app is running; the
    /// launch value comes from `AppConfigurationProtocol.gdprConsent`. Any value, 2 refusals included, marks the user as
    /// subject to GDPR: do not call it for users outside the EEA, the United Kingdom and Switzerland. Call it only after
    /// `startAppServices` has returned: an earlier call is ignored and stops a Debug build. With `xctest_skip_config`
    /// every call is ignored, without the stop.
    func setGDPRConsent(_ consent: GDPRConsent) async
    
    func getDeepLinkInfo(timeout: Double) async throws -> AppfslyerConversionInfo?

    func purchase(_ offering: Offering, activeController: UIViewController?) async -> PurchaseResult?
    
    /// Purchase subscription or non-consumable
    /// - Parameter offering: selected Offering for purchase
    /// - Parameter promoOffer: selected StoreKit Promo Offer for purchase
    /// - Returns: PurchaseResult
    func purchase(_ offering: Offering, promoOffer:StoreKitPromoOffer, activeController: UIViewController?) async -> PurchaseResult?
    
    /// Verify Premium
    /// Check if the user has an active subscription.
    /// - Returns: VerifyPremiumResult
    func verifyPremium() async -> VerifyPremiumResult?
    
    /// Verify All
    /// Check if the user has an active subscription and/or a non-consumable purchases (lifetime).
    /// - Returns: VerifyAllResult
    func verifyAll() async -> VerifyAllResult?
    
    /// Restore
    /// It will check for active subscriptions and purchased non-consumables.
    /// - Returns: RestoreResult
    func restore() async -> RestoreResult?
    
    /// Restore All
    /// It will check for all purchased subscriptions and non-consumables. (Like all purchase history)
    /// - Returns: RestoreResult
    func restoreAll() async -> RestoreResult?
    
    func startAmplitudeSessionReplay() async
    
    func stopAmplitudeSessionReplay() async
}
