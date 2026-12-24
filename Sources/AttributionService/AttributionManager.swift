
import Foundation
import AdSupport
import AdServices
import AppTrackingTransparency

public actor AttributionManager {
    public static var shared: AttributionManager = AttributionManager()
    public var uniqueUserID: String? {
        get async {
            return uniqueID
        }
    }
    
    /// The stored ID comes first: derived once, it stays the same when the IDFV changes later.
    /// With nothing stored and no IDFV it is empty and not stored, so a later call that has an IDFV stores it.
    private var uniqueID: String {
        if let storedID = udProcessor.getUniqueUserID() {
            return storedID
        }
        guard let derivedID = dataProcessor.uuid else {
            return ""
        }
        udProcessor.saveUniqueUserID(derivedID)
        return derivedID
    }
    
    var serverProcessor: AttributionServerProcessorProtocol?
    let udProcessor: AttributionUDProcessorProtocol = AttributionUDProcessor()
    let dataProcessor: AttributionDataProcessorProtocol = AttributionDataProcessor()
    
    var authorizationToken: AttributionServerToken!
    var facebookData: AttributionFacebookModel? = nil
    var appsflyerID: String? = nil
    var appEnvironment: String? = nil
    var doNotSellOrShare = false
    private var adConsent: (isAdUserDataGranted: Bool, isAdPersonalizationGranted: Bool)? = nil
    private var sendingConsent: AttributionConsentFields? = nil
    public var installError: Error? = nil
        
    fileprivate func validateToken(_ token: AttributionServerToken?) -> Bool {
        guard authorizationToken != nil else {
            assertionFailure("AttributionManager error: Auth token not found")
            return false
        }
        
        return true
    }
    
    fileprivate func validateInstallAttributed() -> String? {
        let savedUserIDOrNil = udProcessor.getServerUserID()
        return savedUserIDOrNil
    }
    
    fileprivate func collectInstallData() async -> AttributionInstallRequestModel {
        let attributionDetails:AttributionDetails? = await dataProcessor.attributionDetails()
        
        let sdkVersion = dataProcessor.sdkVersion
        let osVersion = dataProcessor.osVersion
        let appVersion = dataProcessor.appVersion
        let uuid = uniqueID
        let tracking = currentTracking
        let idfv = dataProcessor.idfv
        let storeCountry = dataProcessor.storeCountry
        
        var saFields: AttributionInstallRequestModel.SAFields?
        if let attributionDetails = attributionDetails {
            if let details = attributionDetails.details {
                saFields = AttributionInstallRequestModel.SAFields(data: details)
            }else{
                saFields = AttributionInstallRequestModel.SAFields(token: attributionDetails.attributionToken )
            }
        }
        
        var fbFields: AttributionInstallRequestModel.FBFields? = nil
        if let data = facebookData {
            fbFields = AttributionInstallRequestModel.FBFields(userId: data.fbUserId, userData: data.fbUserData, anonymousId: data.fbAnonId)
        }
        
        let parameters = AttributionInstallRequestModel(userId: uuid,
                                                        idfa: tracking.idfa,
                                                        idfv: idfv,
                                                        sdkVersion: sdkVersion,
                                                        osVersion: osVersion,
                                                        appVersion: appVersion,
                                                        limitAdTracking: tracking.limitAdTracking,
                                                        storeCountry: storeCountry,
                                                        appsflyerId: appsflyerID,
                                                        iosATT: tracking.iosATT,
                                                        environment: appEnvironment,
                                                        fb: fbFields, sa: saFields,
                                                        consent: currentConsent)
        return parameters
    }
    
    private var currentTracking: (idfa: String?, limitAdTracking: Bool, iosATT: UInt) {
        return (dataProcessor.idfa, !dataProcessor.isAdTrackingEnabled, ATTrackingManager.trackingAuthorizationStatus.rawValue)
    }
    
    private var currentConsent: AttributionConsentFields? {
        guard adConsent != nil || doNotSellOrShare else { return nil }
        return AttributionConsentFields(adConsent: adConsent, doNotSellOrShare: doNotSellOrShare ? true : nil)
    }
    
    fileprivate func sendInstallData(_ data: AttributionInstallRequestModel, authToken: AttributionServerToken) async -> AttributionManagerResult? {
        let result = await serverProcessor?.sendInstallAnalytics(parameters: data, authToken: authorizationToken, isBackgroundSession: false)
        return handleSendInstallResponse(result?.dict, error: result?.error, parameters: data)
    }
    
    fileprivate func checkAndSendPurchase(_ details: AttributionPurchaseModel) async {
        let userIdOrNil = udProcessor.getServerUserID()
        
        guard let userId = userIdOrNil else {
            self.udProcessor.savePurchaseData(details)
            return
        }
        
        await formAndSendPurchase(userId: userId, details: details)
    }
    
    fileprivate func formAndSendPurchase(userId: String, details: AttributionPurchaseModel) async {
        let subIdentifier = details.subscriptionIdentifier
        let price = details.price
        let introductoryPrice = details.introductoryPrice
        let currency = details.currencyCode
        let purchaseToken = dataProcessor.receiptToken
        let jws = details.jws
        let originalTransactionID = details.originalTransactionID
        let decodedTransaction = details.decodedTransaction
        let uuid = uniqueID
        
        let introPrice = introductoryPrice ?? 0
        
        let anal = AttrubutionPurchaseRequestModel(productId: subIdentifier,
                                                           purchaseId: purchaseToken,
                                                           userId: uuid,
                                                           adid: userId,
                                                           version: 2,
                                                           signedTransaction: jws,
                                                           decodedTransaction: decodedTransaction,
                                                           originalTransactionID:originalTransactionID,
                                                           paymentDetails: AttrubutionPurchaseRequestModel.PaymentDetails(price: price,
                                                                                                                          introductoryPrice: introPrice,
                                                                                                                          currency: currency))
        
        let result = await serverProcessor?.sendPurchaseAnalytics(analytics: anal, userId: userId, authToken: authorizationToken, isBackgroundSession: false)
        
        handleSendPurchaseResult(result ?? false, details: details)
    }
    
    fileprivate func handleSendInstallResponse(_ response: [String: String]?, error: Error?,
                                               parameters: AttributionInstallRequestModel) -> AttributionManagerResult? {
        guard error == nil else {
            self.installError = error
            udProcessor.saveInstallData(parameters)
            return nil
        }
        
        guard let result = response, let uuid = result["uuid"] else {
            self.installError = error
            udProcessor.saveInstallData(parameters)
            return nil
        }
        
        self.installError = nil
        
        var attributionToSend: [String: String]
        var isAB = false
        if let attribution = result as? [String: String] {
            attributionToSend = attribution
            attributionToSend.removeValue(forKey: "uuid")
            attributionToSend.removeValue(forKey: "isAB")
            isAB = ((attribution["isAB"] ?? "0") as NSString).boolValue
        } else {
            attributionToSend = [String: String]()
        }
        
        let idfv = result["idfv"] as? String
        let attrResult = AttributionManagerResult(userUUID: uuid, idfv: idfv,
                                              asaAttribution: attributionToSend, isIPAT: isAB)
        udProcessor.saveInstallResult(attrResult)
        udProcessor.saveServerUserID(uuid)
        udProcessor.deleteSavedInstallData()
        installConsentDidReachServer(parameters.consent)
        
        return attrResult
    }
    
    fileprivate func handleSendPurchaseResult(_ result: Bool,
                                              details: AttributionPurchaseModel) {
        if result == true {
            udProcessor.deleteSavedPurchaseData()
        } else {
            udProcessor.savePurchaseData(details)
        }
        checkAndSendAppTransaction()
    }
    
    /// Not awaited by its callers: the purchase result for the Host app would otherwise wait for StoreKit and this request.
    fileprivate func checkAndSendAppTransaction() {
        guard udProcessor.getAppTransactionSent() == false,
              udProcessor.getServerUserID() != nil,
              let appsflyerID, appsflyerID.isEmpty == false,
              let authorizationToken else {
            return
        }
        
        Task {
            guard let appTransactionID = await dataProcessor.appTransactionID() else {
                return
            }
            let parameters = AttributionAppTransactionRequestModel(appsflyerId: appsflyerID, appTransactionID: appTransactionID)
            if await serverProcessor?.sendAppTransaction(parameters: parameters, authToken: authorizationToken) == true {
                udProcessor.saveAppTransactionSent()
            }
        }
    }
    
    /// One request at a time, so the server gets the values in the order they were saved.
    /// Not awaited by its callers: without network the request waits for it.
    fileprivate func sendSavedConsent() {
        guard sendingConsent == nil,
              validateInstallAttributed() != nil,
              serverProcessor != nil,
              let authorizationToken,
              let appsflyerID, appsflyerID.isEmpty == false,
              let consent = udProcessor.getConsentData() else {
            return
        }
        
        sendingConsent = consent
        let parameters = AttributionConsentRequestModel(appsflyerId: appsflyerID, consent: consent)
        Task {
            let isDelivered = await serverProcessor?.sendConsent(parameters: parameters, authToken: authorizationToken) ?? false
            consentRequestDidEnd(isDelivered: isDelivered)
        }
    }
    
    fileprivate func consentRequestDidEnd(isDelivered: Bool) {
        let sentConsent = sendingConsent
        sendingConsent = nil
        
        if udProcessor.getConsentData() != sentConsent {
            sendSavedConsent()
        } else if isDelivered {
            udProcessor.deleteSavedConsentData()
        }
    }
    
    fileprivate func installConsentDidReachServer(_ consent: AttributionConsentFields?) {
        guard sendingConsent == nil else { return }
        
        if udProcessor.getConsentData() == consent {
            udProcessor.deleteSavedConsentData()
        } else {
            sendSavedConsent()
        }
    }
    
    fileprivate func getCorrectUUID() -> String {
        let result: String
        if #available(iOS 14, *) {
            let status = ATTrackingManager.trackingAuthorizationStatus
            if status == .authorized {
                let idfaOrNil = dataProcessor.idfa
                let uuid = uniqueID
                result = idfaOrNil ?? uuid
            } else {
                if let savedGeneratedUUID = udProcessor.getGeneratedToken() {
                    result = savedGeneratedUUID
                } else {
                    let generatedUUID = dataProcessor.generateUniqueToken()
                    udProcessor.saveGeneratedToken(generatedUUID)
                    
                    result = generatedUUID
                }
            }
        } else {
            let idfaOrNil = dataProcessor.idfa
            let uuid = uniqueID
            result = idfaOrNil ?? uuid
        }
        
        return result
    }
    
    fileprivate func sendFCMToken(userId: String, fcmToken: String, localization: String, completion: @escaping (Bool) -> Void) {
        let parameters = FCMTokenRequestModel(userId: userId, fcmToken: fcmToken, localization: localization, environment: appEnvironment)
        
        serverProcessor?.sendFCMToken(parameters: parameters,
                                   authToken: authorizationToken,
                                   isBackgroundSession: false) { success in
            if success {
                self.udProcessor.saveFCMToken(fcmToken)
            }
            completion(success)
        }
    }
    
    public func checkAndSendSavedFCMToken(fcmToken: String, userId: String, localization: String, completion: @escaping (FcmTokenUpdateResult) -> Void) {
        let savedToken = udProcessor.getFCMToken()
        if savedToken != fcmToken {
            sendFCMToken(userId: userId, fcmToken: fcmToken, localization: localization) { success in
                completion(success ? .updated : .failed)
            }
        }else{
            completion(.notRequired)
        }
    }
    
}

extension AttributionManager: AttributionManagerProtocol {
    public var savedUserUUID: String? {
        get async {
            return udProcessor.getServerUserID()
        }
    }
    
    public var installResultData: AttributionManagerResult? {
        get async {
            return udProcessor.getInstallResult()
        }
    }
    
    public func configure(config: AttributionConfigData) async {
        self.facebookData = config.facebookData
        self.appsflyerID = config.appsflyerID
        self.appEnvironment = config.appEnvironment
        doNotSellOrShare = config.doNotSellOrShare
        adConsent = config.adConsent
        authorizationToken = config.authToken
        
        serverProcessor = AttributionServerProcessor(installServerURLPath: config.installServerURLPath,
                                                       purchaseServerURLPath: config.purchaseServerURLPath,
                                                       installPath: config.installPath,
                                                     purchasePath: config.purchasePath,
                                                     tokensPath: config.tokensPath)
    }
    
    public func configureURLs(config: AttributionConfigURLs) async {
        serverProcessor = AttributionServerProcessor(installServerURLPath: config.installServerURLPath,
                                               purchaseServerURLPath: config.purchaseServerURLPath,
                                               installPath: config.installPath,
                                                     purchasePath: config.purchasePath,
                                                     tokensPath: config.tokensPath)
    }
    
    public func syncOnAppStart() async -> AttributionManagerResult? {
        await syncOnAppStart(onInstallCompleted: { _ in })
    }
    
    /// Calls `onInstallCompleted` once on every path, before a saved purchase is sent, so the attribution update does not wait for it.
    package func syncOnAppStart(onInstallCompleted: @Sendable (Error?) async -> Void) async -> AttributionManagerResult? {
        guard validateToken(authorizationToken) else {
            await onInstallCompleted(installError)
            return nil
        }
        
        var installResult: AttributionManagerResult? = nil
        var userID = validateInstallAttributed()
        let wasRegistered = userID != nil
        if userID == nil {
            var installData: AttributionInstallRequestModel
            if let savedInstallData = udProcessor.getInstallData() {
                installData = savedInstallData
                // Without it the server would get the consent of the launch that saved the request.
                installData.consent = currentConsent
                // Without them the server would get the IDFA after the person withdrew tracking permission, or no IDFA after a late "Allow".
                let tracking = currentTracking
                installData.idfa = tracking.idfa
                installData.limitAdTracking = tracking.limitAdTracking
                installData.iosATT = tracking.iosATT
            } else {
                installData = await collectInstallData()
            }
            installResult = await sendInstallData(installData, authToken: authorizationToken)
            userID = installResult?.userUUID
        }
        
        // Read before the callback: a concurrent purchase can clear the saved purchase during it.
        let savedPurchase = udProcessor.getPurchaseData()
        await onInstallCompleted(installError)
        
        // Before the saved purchase is sent, so the request does not wait for the purchase response; the purchase send checks again when it ends.
        checkAndSendAppTransaction()
        // A new install already handled its consent in `handleSendInstallResponse`.
        if wasRegistered {
            sendSavedConsent()
        }
        if let userID, let savedPurchase {
            await formAndSendPurchase(userId: userID, details: savedPurchase)
        }
        return installResult
    }
    
    public func syncPurchase(data: AttributionPurchaseModel) async {
        guard authorizationToken != nil else {
            assertionFailure("AttributionManager error: Auth token not found")
            return
        }
        
        await checkAndSendPurchase(data)
    }
    
    /// A request only on a change, so a user who never turned Do Not Sell on sends no Do Not Sell field.
    package func setDoNotSellOrShare(_ isOn: Bool) {
        guard doNotSellOrShare != isOn else { return }
        doNotSellOrShare = isOn
        udProcessor.saveConsentData(AttributionConsentFields(adConsent: adConsent, doNotSellOrShare: isOn))
        sendSavedConsent()
    }
    
    package func setAdConsent(isAdUserDataGranted: Bool, isAdPersonalizationGranted: Bool) {
        adConsent = (isAdUserDataGranted, isAdPersonalizationGranted)
        // Replaces the queued value, so a Do Not Sell value not delivered yet goes with the answer.
        let doNotSell = doNotSellOrShare ? true : udProcessor.getConsentData()?.doNotSellOrShare
        udProcessor.saveConsentData(AttributionConsentFields(adConsent: adConsent, doNotSellOrShare: doNotSell))
        sendSavedConsent()
    }
    
}
