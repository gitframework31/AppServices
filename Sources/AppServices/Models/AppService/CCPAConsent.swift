
import Foundation

public struct CCPAConsent: Codable, Equatable, Sendable {
    public let doNotSellOrShare: Bool
    /// `nil` when the app has no "Limit the Use of My Sensitive Personal Information" switch.
    /// Only stored and returned: it goes to no service and changes nothing in the framework.
    public let limitSensitiveInfo: Bool?
    
    public init(doNotSellOrShare: Bool, limitSensitiveInfo: Bool? = nil) {
        self.doNotSellOrShare = doNotSellOrShare
        self.limitSensitiveInfo = limitSensitiveInfo
    }
}
