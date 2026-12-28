
import Foundation

class AttributionUDProcessor: AttributionUDProcessorProtocol {
    let userDefaults = UserDefaults.standard
    
    fileprivate let installDataKey = "ANALYTICS_DATA_TO_SAVE"
    fileprivate let serverUserIDKey = "ANALYTICS_USER_ID"
    fileprivate let purchaseDataKey = "ANALYTICS_PURCHASE_DATA"
    fileprivate let generatedTokenKey = "ANALYTICS_GENERATED_TOKEN"
    fileprivate let installResult = "ANALYTICS_INSTALL_RESULT"
    fileprivate let fcmTokenKey = "ANALYTICS_FCM_TOKEN"
    fileprivate let uniqueUserIDKey = "STORED_UUID_KEY"
    fileprivate let appTransactionSentKey = "ANALYTICS_APP_TRANSACTION_SENT"
    fileprivate let consentDataKey = "ANALYTICS_CONSENT_DATA"
    
    func getUniqueUserID() -> String? {
        return userDefaults.string(forKey: uniqueUserIDKey)
    }
    
    func saveUniqueUserID(_ id: String) {
        userDefaults.set(id, forKey: uniqueUserIDKey)
    }
    
    func getInstallData() -> AttributionInstallRequestModel? {
        let dataOrNil = userDefaults.object(forKey: installDataKey) as? Data
        
        guard let data = dataOrNil else {
            return nil
        }
        
        let analytics = try? JSONDecoder().decode(AttributionInstallRequestModel.self, from: data)
        return analytics
    }
    
    func saveInstallData(_ data: AttributionInstallRequestModel) {
        // A retry reads the IDFA again, and Apple advises against storing it.
        var savedData = data
        savedData.idfa = nil
        let jsonDataOrNil = try? JSONEncoder().encode(savedData)
        
        guard let jsonData = jsonDataOrNil else {
            print("[AppServices] \n\n\nATTRIBUTION IS NOT SAVED\n\n\n")
            return
        }
        
        userDefaults.set(jsonData, forKey: installDataKey)
        userDefaults.synchronize()
    }
    
    func getInstallResult() -> AttributionManagerResult? {
        return userDefaults.value(AttributionManagerResult.self, forKey: installResult)
    }
    
    func saveInstallResult(_ result: AttributionManagerResult?) {
        userDefaults.set(encodable: result, forKey: installResult)
        userDefaults.synchronize()
    }
    
    func getGeneratedToken() -> String? {
        return userDefaults.string(forKey: generatedTokenKey)
    }
    
    func saveGeneratedToken(_ token: String) {
        userDefaults.set(token, forKey: generatedTokenKey)
        userDefaults.synchronize()
    }
    
    func getPurchaseData() -> AttributionPurchaseModel? {
        let dataOrNil = userDefaults.object(forKey: purchaseDataKey) as? Data
        
        guard let data = dataOrNil else {
            return nil
        }
        
        let analytics = try? JSONDecoder().decode(AttributionPurchaseModel.self, from: data)
        return analytics
    }
    
    func savePurchaseData(_ data: AttributionPurchaseModel) {
        let jsonDataOrNil = try? JSONEncoder().encode(data)
        
        guard let jsonData = jsonDataOrNil else {
            print("[AppServices] \n\n\nATTRIBUTION IS NOT SAVED\n\n\n")
            return
        }
        
        userDefaults.set(jsonData, forKey: purchaseDataKey)
        userDefaults.synchronize()
    }
    
    func getServerUserID() -> String? {
        return userDefaults.string(forKey: serverUserIDKey)
    }
    
    func saveServerUserID(_ id: String) {
        userDefaults.set(id, forKey: serverUserIDKey)
        userDefaults.synchronize()
    }
    
    func deleteSavedInstallData() {
        userDefaults.removeObject(forKey: installDataKey)
        userDefaults.synchronize()
    }
    
    func deleteSavedPurchaseData() {
        userDefaults.removeObject(forKey: purchaseDataKey)
        userDefaults.synchronize()
    }
    
    func getAppTransactionSent() -> Bool {
        return userDefaults.bool(forKey: appTransactionSentKey)
    }
    
    func saveAppTransactionSent() {
        userDefaults.set(true, forKey: appTransactionSentKey)
        userDefaults.synchronize()
    }
    
    func getConsentData() -> AttributionConsentFields? {
        return userDefaults.value(AttributionConsentFields.self, forKey: consentDataKey)
    }
    
    func saveConsentData(_ data: AttributionConsentFields) {
        userDefaults.set(encodable: data, forKey: consentDataKey)
        userDefaults.synchronize()
    }
    
    func deleteSavedConsentData() {
        userDefaults.removeObject(forKey: consentDataKey)
        userDefaults.synchronize()
    }
    
    func getFCMToken() -> String? {
        return userDefaults.string(forKey: fcmTokenKey)
    }
    
    func saveFCMToken(_ token: String) {
        userDefaults.set(token, forKey: fcmTokenKey)
        userDefaults.synchronize()
    }
}

@propertyWrapper struct UserDefaultAccess<T: Codable> {
    let key: String
    let defaultValue: T
    let userDefaults: UserDefaultsService

    init(
        key: String,
        defaultValue: T,
        userDefaults: UserDefaultsService = UserDefaults.standard
    ) {
        self.key = key
        self.defaultValue = defaultValue
        self.userDefaults = userDefaults
    }

    var wrappedValue: T {
        get {
            return userDefaults.value(T.self, forKey: key) ?? defaultValue
        }
        set {
            userDefaults.set(encodable: newValue, forKey: key)
        }
    }
}

protocol UserDefaultsService {
    func set<T: Encodable>(encodable: T, forKey key: String)
    func value<T: Decodable>(_ type: T.Type, forKey key: String) -> T?
}

extension UserDefaults: UserDefaultsService {
    func set<T: Encodable>(encodable: T, forKey key: String) {
        if let data = try? JSONEncoder().encode(encodable) {
            set(data, forKey: key)
        }
    }

    func value<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        if let data = object(forKey: key) as? Data,
            let value = try? JSONDecoder().decode(type, from: data) {
            return value
        }
        return nil
    }
}
