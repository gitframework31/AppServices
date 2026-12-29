import Foundation

public struct UserInfo: Codable {
    public var userSource: UserNetworkSource
    /// Whether the attribution server counts the install as IPAT. `nil` until a read of attribution has taken the server's answer, which can be later than `.finished`.
    public var isIPAT: Bool?
    public var attrInfo: [String: String]?
    
    public init(userSource: UserNetworkSource, isIPAT: Bool?, attrInfo: [String : String]? = nil) {
        self.userSource = userSource
        self.isIPAT = isIPAT
        self.attrInfo = attrInfo
    }
    
    /// `false` only once the server has said the install is not IPAT.
    public var confidentIPAT: Bool {
        isIPAT != false
    }
}
