import Foundation

/// A field without a value is not sent: the server changes only the fields it receives.
internal struct AttributionConsentFields: Codable, Equatable {
    let gdprApplies: Bool?
    let adUserData: Bool?
    let adPersonalization: Bool?
    let doNotSellOrShare: Bool?
    
    init(adConsent: (isAdUserDataGranted: Bool, isAdPersonalizationGranted: Bool)?, doNotSellOrShare: Bool?) {
        gdprApplies = adConsent == nil ? nil : true
        adUserData = adConsent?.isAdUserDataGranted
        adPersonalization = adConsent?.isAdPersonalizationGranted
        self.doNotSellOrShare = doNotSellOrShare
    }
}
