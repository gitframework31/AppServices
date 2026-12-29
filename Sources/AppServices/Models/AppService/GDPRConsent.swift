import Foundation

public struct GDPRConsent: Sendable {
    public let isAdUserDataGranted: Bool
    public let isAdPersonalizationGranted: Bool
    
    public init(isAdUserDataGranted: Bool, isAdPersonalizationGranted: Bool) {
        self.isAdUserDataGranted = isAdUserDataGranted
        self.isAdPersonalizationGranted = isAdPersonalizationGranted
    }
}
