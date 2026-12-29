
import Foundation

public struct CCPAConsent: Equatable, Sendable {
    public let doNotSellOrShare: Bool
    /// `nil` when the app has no "Limit the Use of My Sensitive Personal Information" switch.
    /// The framework accepts it and passes it to no service.
    public let limitSensitiveInfo: Bool?
    
    public init(doNotSellOrShare: Bool, limitSensitiveInfo: Bool? = nil) {
        self.doNotSellOrShare = doNotSellOrShare
        self.limitSensitiveInfo = limitSensitiveInfo
    }
}
