
import Foundation
#if !COCOAPODS
import AppsflyerService
#endif

public protocol AppConfigurationProtocol {
    var appSettings: AppSettingsProtocol { get }
    var remoteConfigDataSource: any AppRemoteConfigProtocol { get }
    var amplitudeDataSource: any AnalyticsConfigurationProtocol { get }
    var paywallDataSource: any AppPaywallDataProtocol { get }
    var useDefaultATTRequest: Bool { get }
    var configurationTimeout: Int { get }
    var attServerData: any AttributionDataProtocol { get }
    var sentryConfigDataSource: (any SentryDataSourceProtocol)? { get }
    /// The user's CCPA choices at launch. Save them in the app and return them here at every launch: a change passed to
    /// `setCCPAConsent(_:)` lasts at most until the app is terminated. Call that method only after `startAppServices` has
    /// returned.
    var ccpaConsent: CCPAConsent { get }
    /// The user's answers on the app's ad consent screen (GDPR) at launch. Save them in the app and return them here at
    /// every launch: a change passed to `setGDPRConsent(_:)` lasts at most until the app is terminated. `nil`: GDPR does
    /// not apply to the user, or there is no answer yet. Any value, 2 refusals included, marks the user as subject to
    /// GDPR, so return `nil` for everyone outside the EEA, the United Kingdom and Switzerland.
    var gdprConsent: GDPRConsent? { get }
}

public extension AppConfigurationProtocol {
    var useDefaultATTRequest: Bool { return true }
    
    var configurationTimeout: Int {
        return 6
    }
    
    var ccpaConsent: CCPAConsent {
        return CCPAConsent(doNotSellOrShare: false, limitSensitiveInfo: nil)
    }

    var gdprConsent: GDPRConsent? {
        return nil
    }
    
    var appsflyerConfig: AppsflyerConfigurationData {
        return AppsflyerConfigurationData(appsFlyerDevKey: appSettings.appsFlyerKey,
                                          appleAppID: appSettings.appID)
    }
}
