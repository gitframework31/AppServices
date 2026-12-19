
import Foundation
import AdSupport
import AdServices
import StoreKit
import AppTrackingTransparency

class AttributionDataProcessor: AttributionDataProcessorProtocol {
    var idfa: String? {
        let idfaOrNil: String?

        if isAdTrackingEnabled {
            idfaOrNil = ASIdentifierManager.shared().advertisingIdentifier.uuidString
        } else {
            idfaOrNil = nil
        }
        
        return idfaOrNil
    }
    
    var idfv: String? {
        let uuid = UIDevice.current.identifierForVendor?.uuidString ?? ""
        return uuid
    }
    
    /// `nil` while the system has no IDFV, for example after a restart of the device until its first unlock.
    var uuid: String? {
        guard let idfv = UIDevice.current.identifierForVendor?.uuidString else {
            return nil
        }
        let range = idfv.index(idfv.startIndex, offsetBy: 14)
        return idfv.replacingCharacters(in: range...range, with: "F")
    }
    
    /// The attribution server tells this package apart by the `appservices-` prefix.
    var sdkVersion: String {
        return "appservices-2.0.0"
    }
    
    var osVersion: String {
        let version = UIDevice.current.systemVersion
        return version
    }
    
    var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        return version
    }
    
    var isAdTrackingEnabled: Bool {
        let attStatus = ATTrackingManager.trackingAuthorizationStatus
        return attStatus == .authorized
    }
    
    func attributionDetails() async -> AttributionDetails? {
        guard let attToken = try? AAAttribution.attributionToken() else {
            print("[AppServices] Failed to retrieve AAAttribution.attributionToken()")
            
#if targetEnvironment(simulator)
            return AttributionDetails(details: ["token": "eyJ2IjoiMS4wIiwiaXAiOiIxOTIuMC4yLjEiLCJkIjoidXNlciIsInRzIjoxNjk1Njg3NjAwfQ=="], attributionToken: "eyJ2IjoiMS4wIiwiaXAiOiIxOTIuMC4yLjEiLCJkIjoidXNlciIsInRzIjoxNjk1Njg3NjAwfQ==")
#else
            return nil
#endif
            
        }
        
        return AttributionDetails(details: ["token": attToken], attributionToken: attToken)
    }
    
    func appTransactionID() async -> String? {
        guard #available(iOS 16.0, *) else {
            return nil
        }
        guard case .verified(let appTransaction) = try? await AppTransaction.shared,
              appTransaction.appTransactionID.isEmpty == false else {
            return nil
        }
        return appTransaction.appTransactionID
    }
    
    var storeCountry: String {
        if #available(iOS 13.0, *) {
            let country = SKPaymentQueue.default().storefront?.countryCode ?? ""
            return country
        }
        
        return ""
    }
    
    var receiptToken: String {
        if let appStoreReceiptURL = Bundle.main.appStoreReceiptURL,
            FileManager.default.fileExists(atPath: appStoreReceiptURL.path) {

            do {
                let receiptData = try Data(contentsOf: appStoreReceiptURL, options: .alwaysMapped)
                print("[AppServices] Successfully read receipt data \(receiptData)")
                let receiptString = receiptData.base64EncodedString(options: [])
                return receiptString
            }
            catch {
                print("[AppServices] Couldn't read receipt data with error: " + error.localizedDescription)
                return ""
            }
        }
        return ""
    }
    
    func generateUniqueToken() -> String {
        let uuidSize = MemoryLayout<uuid_t>.size
        let uuidStringSize = MemoryLayout<uuid_string_t>.size
        let uuidPointer = UnsafeMutablePointer<UInt8>.allocate(capacity: uuidSize)
        let uuidStringPointer = UnsafeMutablePointer<Int8>.allocate(capacity: uuidStringSize)

        uuid_generate_time(uuidPointer)
        uuid_unparse(uuidPointer, uuidStringPointer)

        let uuidString = NSString(utf8String: uuidStringPointer) as String?
        uuidPointer.deallocate()
        uuidStringPointer.deallocate()
        
        assert(uuidString != nil, "uuid (V1 style) failed")
        guard let uuid = uuidString else {
            return ""
        }
        
        return uuid
    }
}
