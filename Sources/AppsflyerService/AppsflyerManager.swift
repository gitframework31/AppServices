import UIKit
import AppsFlyerLib

public actor AppfslyerManager: NSObject {
    
    public func getDeeplinkResult() async -> [String: String]? {
        return UserDefaults.standard.object(forKey: deepLinkResultUDKey) as? [String: String]
    }
    
    public func setDeeplinkResult(_ newValue: [String: String]?) async {
        guard await getDeeplinkResult() == nil, newValue != nil else {
            return
        }
        UserDefaults.standard.set(newValue, forKey: deepLinkResultUDKey)
    }
    
    public func hasConversionDataBeenReceived() async -> Bool {
        return UserDefaults.standard.bool(forKey: conversionDataReceivedKey)
    }
    
    private func markConversionDataReceived() async {
        UserDefaults.standard.set(true, forKey: conversionDataReceivedKey)
    }
    
    public func waitForConversionDataOnFirstLaunch(timeout: TimeInterval = 15.0) async -> [String: String] {
        if await hasConversionDataBeenReceived() {
            return await getDeeplinkResult() ?? [:]
        }
        
        return await withTaskGroup(of: [String: String].self) { group in
            group.addTask { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return await self?.getDeeplinkResult() ?? [:]
            }
            
            group.addTask { [weak self] in
                while true {
                    if Task.isCancelled {
                        return [:]
                    }
                    
                    if await self?.hasConversionDataBeenReceived() == true {
                        return await self?.getDeeplinkResult() ?? [:]
                    }
                    
                    guard self != nil else {
                        return [:]
                    }
                    
                    do {
                        try await Task.sleep(nanoseconds: 1_000_000_000)
                    } catch {
                        return [:]
                    }
                }
            }
            
            for await result in group {
                group.cancelAll()
                return result
            }
            
            return [:]
        }
    }
    
    private var deepLinkResultUDKey = "appservices_appsflyer_deepLinkResult"
    private var conversionDataReceivedKey = "appservices_appsflyer_conversionDataReceived"
    
    private typealias ConversionDataContinuation = CheckedContinuation<AppfslyerConversionInfo, Error>
    private var conversionDataContinuation: ConversionDataContinuation?
    private var isCollbackReceived = false
    public var deeplinkError: Error? = nil
    private var storedConversionInfo: AppfslyerConversionInfo?
    private var doNotSellOrShare: Bool
    private var adConsent: (isAdUserDataGranted: Bool, isAdPersonalizationGranted: Bool)?
    private let onConversionDataReceived: @Sendable () async -> Void
    private let onConversionDataFailed: @Sendable (Error) async -> Void
    
    private func setContinuation(_ continuation: ConversionDataContinuation) {
        self.conversionDataContinuation = continuation
    }
    
    private func handleTimeout() {
        if !isCollbackReceived {
            conversionDataContinuation?.resume(throwing: AppsflyerError.timeout)
            conversionDataContinuation = nil
        }
    }
    
    private func updateContinuation(_ result: AppfslyerConversionInfo) {
        isCollbackReceived = true
        conversionDataContinuation?.resume(returning: result)
        conversionDataContinuation = nil
    }
    
    private func updateContinuation(_ error: Error) {
        conversionDataContinuation?.resume(throwing: error)
        conversionDataContinuation = nil
    }
    
    /// `onConversionDataReceived` runs at the end of every successful conversion data callback.
    public init(config: AppsflyerConfigurationData, onConversionDataReceived: @escaping @Sendable () async -> Void = {}) {
        self.init(config: config, doNotSellOrShare: false, adConsent: nil, onConversionDataReceived: onConversionDataReceived, onConversionDataFailed: { _ in })
    }
    
    /// `onConversionDataFailed` runs at the end of every failed conversion data callback.
    package init(config: AppsflyerConfigurationData,
                 doNotSellOrShare: Bool,
                 adConsent: (isAdUserDataGranted: Bool, isAdPersonalizationGranted: Bool)?,
                 onConversionDataReceived: @escaping @Sendable () async -> Void,
                 onConversionDataFailed: @escaping @Sendable (Error) async -> Void) {
        self.doNotSellOrShare = doNotSellOrShare
        self.adConsent = adConsent
        self.onConversionDataReceived = onConversionDataReceived
        self.onConversionDataFailed = onConversionDataFailed
        super.init()
        AppsFlyerLib.shared().appsFlyerDevKey = config.appsFlyerDevKey
        AppsFlyerLib.shared().appleAppID = config.appleAppID
        AppsFlyerLib.shared().delegate = self
        AppsFlyerLib.shared().setSharingFilterForPartners(Self.sharingFilter(doNotSellOrShare))
        Self.setConsentData(adConsent)
#if DEBUG
        AppsFlyerLib.shared().isDebug = true
#else
        AppsFlyerLib.shared().isDebug = false
#endif
    }
    
    private func parseDeepLink(_ conversionInfo: [AnyHashable : Any]) -> [String: String] {
        var appsFlyerProperties = [String: String]()
        let network = conversionInfo["media_source"] as? String
        if let network {
            appsFlyerProperties["network"] = network
        }
        
        let campaign = conversionInfo["campaign"] as? String
        if let campaign {
            appsFlyerProperties["campaignName"] = campaign
        }
        let adSet = conversionInfo["af_adset"] as? String
        if let adSet {
            appsFlyerProperties["adGroupName"] = adSet
        }
        let ad = conversionInfo["af_ad"] as? String
        if let ad {
            appsFlyerProperties["ad"] = ad
        }
        let dpValue = conversionInfo["deep_link_value"] as? String
        let dpValue1 = conversionInfo["af_dp"] as? String
        if let dpValue {
            appsFlyerProperties["deep_link_value"] = dpValue
        } else if let dpValue1 {
            appsFlyerProperties["deep_link_value"] = dpValue1
        }
        return appsFlyerProperties
    }
    
    /// `nil` clears the filter, `["all"]` covers every current and future partner.
    private static func sharingFilter(_ doNotSellOrShare: Bool) -> [String]? {
        return doNotSellOrShare ? ["all"] : nil
    }
    
    private func applySharingFilter() {
        AppsFlyerLib.shared().setSharingFilterForPartners(Self.sharingFilter(doNotSellOrShare))
    }

    /// `nil` sends nothing: `isUserSubjectToGDPR: false` would also mark a user in the EEA who has not answered yet.
    private static func setConsentData(_ consent: (isAdUserDataGranted: Bool, isAdPersonalizationGranted: Bool)?) {
        guard let consent else { return }
        AppsFlyerLib.shared().setConsentData(AppsFlyerConsent(isUserSubjectToGDPR: true,
                                                              hasConsentForDataUsage: NSNumber(value: consent.isAdUserDataGranted),
                                                              hasConsentForAdsPersonalization: NSNumber(value: consent.isAdPersonalizationGranted)))
    }
}

extension AppfslyerManager: AppfslyerManagerProtocol {
    public var appsflyerID: String {
        AppsFlyerLib.shared().getAppsFlyerUID()
    }
    
    public func getCustomerUserID() async -> String? {
        return AppsFlyerLib.shared().customerUserID
    }
    
    public func setCustomerUserID(_ newValue: String?) async {
        AppsFlyerLib.shared().customerUserID = newValue
    }
    
    public nonisolated func application(_ application: UIApplication, continue userActivity: NSUserActivity,
                                        restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
        return AppsFlyerLib.shared().continue(userActivity, restorationHandler: nil)
    }
    
    public nonisolated func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        AppsFlyerLib.shared().registerUninstall(deviceToken)
    }
    
    public nonisolated func application( _ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey : Any] ) {
        AppsFlyerLib.shared().handleOpen(url, options: options)
    }
    
    public nonisolated func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable : Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        AppsFlyerLib.shared().handlePushNotification(userInfo)
    }
    
    public func startAppsflyer() async throws {
        applySharingFilter()
        Self.setConsentData(adConsent)
        try await AppsFlyerLib.shared().start()
    }
    
    public func setDoNotSellOrShare(_ isOn: Bool) {
        doNotSellOrShare = isOn
        applySharingFilter()
    }
    
    public func setAdConsent(isAdUserDataGranted: Bool, isAdPersonalizationGranted: Bool) {
        adConsent = (isAdUserDataGranted, isAdPersonalizationGranted)
        Self.setConsentData(adConsent)
    }
    
    public func logTrialPurchase() {
        AppsFlyerLib.shared().logEvent(AFEventStartTrial, withValues: [:])
    }
    
    public func getDeepLinkInfo(timeout: Double) async throws -> AppfslyerConversionInfo {
        if let info = storedConversionInfo {
            return info
        }
        if let error = deeplinkError {
            throw error
        }
        
        if conversionDataContinuation != nil {
            throw AppsflyerError.alreadyInProgress
        }
        
        return try await withCheckedThrowingContinuation({ [weak self] (continuation: ConversionDataContinuation) in
            guard let self = self else {
                continuation.resume(throwing: AppsflyerError.managerDeallocated)
                return
            }
            
            Task {
                await self.setContinuation(continuation)
            }
            
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                Task {
                    await self.handleTimeout()
                }
            }
        })
    }
    
    private func storeConversionData(_ info: AppfslyerConversionInfo) async {
        storedConversionInfo = info
    }
    private func setConversionError(_ error: Error?) async {
        deeplinkError = error
    }
}

extension AppfslyerManager: AppsFlyerLibDelegate {
    public nonisolated func onConversionDataSuccess(_ conversionInfo: [AnyHashable : Any]) {
        Task {
            await setConversionError(nil)
            let deepLinkInfo = await parseDeepLink(conversionInfo.toSendable())
            let appsflyerConversionInfo = AppfslyerConversionInfo(conversionInfo: conversionInfo, deepLinkInfo: deepLinkInfo)
            await storeConversionData(appsflyerConversionInfo)
            await self.setDeeplinkResult(deepLinkInfo)
            await self.markConversionDataReceived()
            await updateContinuation(appsflyerConversionInfo)
            await onConversionDataReceived()
        }
    }
    
    public nonisolated func onConversionDataFail(_ error: Error) {
        Task {
            await setConversionError(error)
            await self.markConversionDataReceived() // Mark as received even on failure
            await updateContinuation(error)
            await onConversionDataFailed(error)
        }
    }
    
    public nonisolated func onAppOpenAttributionFailure(_ error: any Error) {
        Task {
            await setConversionError(error)
            await self.markConversionDataReceived() // Mark as received even on failure
            await updateContinuation(error)
        }
    }
}

extension Dictionary {
    func toSendable() -> [String: Any] {
        var converted: [String: Any] = [:]
        
        for (key, value) in self {
            if let stringKey = key as? String {
                converted[stringKey] = value
            }
        }
        
        return converted
    }
}
