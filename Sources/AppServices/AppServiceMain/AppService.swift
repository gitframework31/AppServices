
import UIKit
import StoreKit
import Combine
#if !COCOAPODS
import AppsflyerService
import FacebookService
import AttributionService
import SubscriptionService
import AmplitudeService
import RemoteConfigService
import SentryService
import FirebaseService
#endif
import AppTrackingTransparency

public actor AppService {
    public static var shared: AppServiceProtocol = internalShared
    static var internalShared = AppService()
    
    public static var uniqueUserID: String? {
        get async {
            return await AttributionManager.shared.uniqueUserID
        }
    }
    
    public static var fcmToken: String? {
        get async {
            return await FirebaseService.shared.fcmToken
        }
    }
    
    public static var sentry:SentryServicePublicProtocol {
        return SentryService.shared
    }
    
    public func getUserInfo() -> UserInfo? {
        guard let data = UserDefaults.standard.data(forKey: "appservices.userAttrInfo"),
              let userInfo = try? JSONDecoder().decode(UserInfo.self, from: data) else {
            return nil
        }
        return userInfo
    }
    
    public func setUserInfo(_ newValue: UserInfo?) {
        if let newValue {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: "appservices.userAttrInfo")
            }
        } else {
            UserDefaults.standard.removeObject(forKey: "appservices.userAttrInfo")
        }
    }
    public static var appServicesStatus:[ServiceType: ServiceStatus] {
        get async {
            return await AppServicesStatus.shared.allStatuses()
        }
    }
    
    let attAnswer = ATTAnswerBox()
    private var isATTRequestInFlight = false
    private var servicesConfigurationTask: Task<Void, Never>?
    private var attAnswerApplicationTask: Task<Void, Never>?
    private var isRemoteConfigLoaded = false
    private var remoteConfigLoadWaiters: [CheckedContinuation<Void, Never>] = []
    private var isFirstReadRemoteConfigUpdateInFlight = false
    private var firstReadRemoteConfigUpdateWaiters: [CheckedContinuation<Void, Never>] = []
    private var isAttributionRead = false
    private var attributionReadWaiters: [CheckedContinuation<Void, Never>] = []
    private var finishedWaiters: [CheckedContinuation<Void, Never>] = []
    private var isChinaDelayOver = false
    private var chinaDelayWaiters: [CheckedContinuation<Void, Never>] = []
    private var installRequestTask: Task<Void, Never>?
    private var consentChangeTask: Task<Void, Never>?
    private var hasInstallRequestEnded = false
    private var launchSteps = LaunchSteps()
    private var appsflyerSession = AppsflyerSessionStatus()
    var isConfigured: Bool = false
    var isConfiguredSend: Bool = false
    
    var configuration: AppConfigurationProtocol?
    var appsflyerManager: AppfslyerManagerProtocol?
    nonisolated(unsafe) var appsflyerProxy: AppfslyerManagerProtocol?
    var facebookManager: FacebookManagerProtocol?
    var purchaseManager: SubscriptionManagerProtocol?
    
    var remoteConfigManager: RemoteConfigManager?
    var analyticsManager: AmplitudeManager?
    var sentryManager: SentryServiceProtocol?
    var firebaseManager: FirebaseService?// = FirebaseService.shared
    
    var idConfigured = false
    
    var handledNoInternetAlert: Bool = false
    var shouldReconfigure = false
    
    var networkMonitor = NetworkManager()
    
    private var continuation: AsyncStream<AppServiceResult>.Continuation?
    private var workTask: Task<Void, Never>?
    
    private func emit(_ event: AppServiceResult) {
        continuation?.yield(event)
    }
    
    private func finish() {
        continuation?.finish()
    }
    
    private func cancelAndClear() {
        workTask?.cancel()
        workTask = nil
        continuation = nil
    }
    
    func configureAll(configuration: AppConfigurationProtocol) -> AsyncStream<AppServiceResult> {
        precondition(continuation == nil, "configureAll already in progress")
        
        let (stream, cont) = AsyncStream<AppServiceResult>.makeStream(bufferingPolicy: .unbounded)
        
        continuation = cont
        
        cont.onTermination = { [weak self] _ in
            Task { await self?.cancelAndClear() }
        }
        
        let environmentVariables = ProcessInfo.processInfo.environment
        
        func verifyTestEnvironment(envVariables: [String: String]) -> Bool {
            return envVariables["xctest_skip_config"] != nil
        }
        
        func handleTestEnvironment(envVariables: [String: String]) async -> AppServiceResult {
            if let _ = environmentVariables["xctest_remote_config_enabled"] {
                remoteConfigManager = RemoteConfigurationManager(deploymentKey: configuration.appSettings.amplitudeDeploymentKey,
                                                                 userInfo: [InternalUserProperty.app_environment.key: AppEnvironment.current.rawValue])
            }
            if let xc_screen_style_full = environmentVariables["xc_screen_style_full"] {
                let screen_style_full = configuration.remoteConfigDataSource.allConfigs.first(where: {$0.key == "subscription_screen_style_full"})
                screen_style_full?.updateValue(xc_screen_style_full)
            }
            
            if let xc_screen_style_h = environmentVariables["xc_screen_style_h"] {
                let hardPaywall = configuration.remoteConfigDataSource.allConfigs.first(where: {$0.key == "subscription_screen_style_h"})
                hardPaywall?.updateValue(xc_screen_style_h)
            }
            
            if let xc_ab_paywall = environmentVariables["xctest_activePaywallName"] {
                let ab_paywall = configuration.remoteConfigDataSource.allConfigs.first(where: {$0.key == "ab_paywall"})
                ab_paywall?.updateValue(xc_ab_paywall)
            }
            
            let result = AppServiceResult.finished
            
            purchaseManager = SubscriptionManager.shared
            let error = await purchaseManager?.initialize(allIdentifiers: configuration.paywallDataSource.allOfferingsIDs, proIdentifiers: configuration.paywallDataSource.allProOfferingsIDs)
            await AppServicesStatus.shared.updateStatus(.completed(error), for: .subscription)
            return result
        }
        
        // Read once: the app may compute it from its own storage, and a value read again later could already be the one
        // a following `setCCPAConsent(_:)` brings; the attribution manager would then see no change and send nothing.
        let launchDoNotSellOrShare = configuration.ccpaConsent.doNotSellOrShare
        // Read once too, so AppsFlyer, Firebase and the attribution manager start with the same ad consent.
        let launchAdConsent = configuration.gdprConsent
        
        purchaseManager = SubscriptionManager.shared
        
        Task {
            let error = await self.purchaseManager?.initialize(allIdentifiers: configuration.paywallDataSource.allOfferingsIDs, proIdentifiers: configuration.paywallDataSource.allProOfferingsIDs)
            await AppServicesStatus.shared.updateStatus(.completed(error), for: .subscription)
        }
        
        // Conversion data can come when no read of attribution is waiting for them, so each successful arrival starts a Repeat read.
        appsflyerManager = AppfslyerManager(config: configuration.appsflyerConfig,
                                            doNotSellOrShare: launchDoNotSellOrShare,
                                            adConsent: launchAdConsent.map { ($0.isAdUserDataGranted, $0.isAdPersonalizationGranted) }) { [weak self] in
            await self?.conversionDataDidArrive()
        } onConversionDataFailed: { [weak self] error in
            await self?.conversionDataDidFail(error)
        }
        
        Task {
            analyticsManager = AmplitudeManager.shared
            
            let amplitudeDataSource = AmplitudeConfigurationData(apiKey: configuration.appSettings.amplitudeSecret,
                                                                 isChinese: AppEnvironment.isChina,
                                                                 customServerUrl: configuration.amplitudeDataSource.customServerURL,
                                                                 sessionReplayConfiguration: .init(shouldStartOnLaunch: configuration.amplitudeDataSource.sessionReplayShouldStartOnLaunch, sampleRateValue: configuration.amplitudeDataSource.sessionReplaySampleRateValue, enableRemoteConfiguration: configuration.amplitudeDataSource.sessionReplayEnableRemoteConfiguration))
            
            await analyticsManager?.configure(with: amplitudeDataSource)
        }
        
        func configureAttribution(configuration: AppConfigurationProtocol) async {
            let facebookData = await AttributionFacebookModel(fbUserId: self.facebookManager?.getUserID() ?? "",
                                                              fbUserData: self.facebookManager?.userData ?? "",
                                                              fbAnonId: self.facebookManager?.anonUserID ?? "")
            let appsflyerToken = await self.appsflyerManager?.appsflyerID
            
            let installPath = "/install-application"
            let purchasePath = "/subscribe"
            let tokensPath = "/tokens"
            let installURLPath = configuration.attServerData.installPath
            let purchaseURLPath = configuration.attServerData.purchasePath
            
            let attributionConfiguration = AttributionConfigData(authToken: configuration.appSettings.attributionServerSecret,
                                                                 installServerURLPath: installURLPath,
                                                                 purchaseServerURLPath: purchaseURLPath,
                                                                 installPath: installPath,
                                                                 purchasePath: purchasePath,
                                                                 appsflyerID: appsflyerToken,
                                                                 appEnvironment: AppEnvironment.current.rawValue,
                                                                 facebookData: facebookData,
                                                                 tokensPath: tokensPath,
                                                                 doNotSellOrShare: launchDoNotSellOrShare,
                                                                 adConsent: launchAdConsent.map { ($0.isAdUserDataGranted, $0.isAdPersonalizationGranted) })
            
            await AttributionManager.shared.configure(config: attributionConfiguration)
        }
        
        func configureServices(configuration: AppConfigurationProtocol) async {
            firebaseManager = await FirebaseService.shared
            await firebaseManager?.setDoNotSellOrShare(launchDoNotSellOrShare)
            if let launchAdConsent {
                await firebaseManager?.setAdConsent(isAdUserDataGranted: launchAdConsent.isAdUserDataGranted,
                                                    isAdPersonalizationGranted: launchAdConsent.isAdPersonalizationGranted)
            }
            sentryManager = SentryService.shared
            
            if let sentryDataSource = configuration.sentryConfigDataSource {
                let sentryConfig = SentryServiceConfig(dsn: sentryDataSource.dsn,
                                                       debug: sentryDataSource.debug,
                                                       tracesSampleRate: sentryDataSource.tracesSampleRate,
                                                       shouldCaptureHttpRequests: sentryDataSource.shouldCaptureHttpRequests,
                                                       httpCodesRange: sentryDataSource.httpCodesRange,
                                                       handledDomains: sentryDataSource.handledDomains)
                await sentryManager?.configure(sentryConfig)
            }
            
            configuration.appSettings.launchCount += 1
            
            facebookManager = FacebookManager()
            
            appsflyerProxy = appsflyerManager
            
            remoteConfigManager = RemoteConfigurationManager(deploymentKey: configuration.appSettings.amplitudeDeploymentKey,
                                                             userInfo: [InternalUserProperty.app_environment.key: AppEnvironment.current.rawValue])
            
            await withTaskGroup(of: Void.self) { group in
                
                group.addTask { [weak self] in
                    guard let self = self else { return }
                    await self.sendStoreCountryUserProperty()
                }
                
                if configuration.appSettings.isFirstLaunch {
                    group.addTask { [weak self] in
                        guard let self = self else { return }
                        await self.sendAppEnvironmentProperty()
                        await self.sendFirstLaunchEvent()
                    }
                }
            }
            
            // After `FacebookManager()`, which the Facebook data are read from. Awaited: the install and tokens requests
            // come after `configureID`, which waits for this task.
            await configureAttribution(configuration: configuration)
        }

        if verifyTestEnvironment(envVariables: environmentVariables) {
            isConfigured = true
            // `configureServices` does not run here, but a purchase still goes to `AttributionManager`, which needs its token.
            Task { await configureAttribution(configuration: configuration) }

            if environmentVariables["xctest_remote_config_enabled"] != nil {
                Task {
                    await remoteConfigManager?.updateRemoteConfig([:]) { [weak self] in
                        guard let self else { return }
                        Task {
                            await self.remoteConfigManager?.configure(
                                self.configuration?.remoteConfigDataSource.allConfigs ?? []
                            ) {
                                Task {
                                    let error = await self.remoteConfigManager?.remoteError
                                    await AppServicesStatus.shared.updateStatus(.completed(error), for: .remoteConfig)
                                    let result = await handleTestEnvironment(envVariables: environmentVariables)
                                    await self.emit(result)
                                }
                            }
                        }
                    }
                }
            } else {
                Task {
                    let result = await handleTestEnvironment(envVariables: environmentVariables)
                    emit(result)
                }
            }
        }
        
        if !isConfigured {
            isConfigured = true
            
            self.configuration = configuration
            
            servicesConfigurationTask = Task {
                await configureServices(configuration: configuration)
            }
            
            NotificationCenter.default.addObserver(forName:  UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                Task { await self.handleActivation() }
            }
            NotificationCenter.default.addObserver(forName:  UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                // Not in a task: the app can be suspended before it runs, and the activation could then come first.
                MainActor.assumeIsolated { self?.isAppsflyerStartDue = true }
            }
            NotificationCenter.default.addObserver(forName:  NSNotification.Name("FCMTokenUpdated"), object: nil, queue: .main) { [weak self] notification in
                guard let self else { return }
                Task { await self.handleFCMTokenUpdate(notification) }
            }
            
            handleActivation()
        }
        
        // The ATT answer is applied here, once per Launch, whether it was accepted before this
        // start (an early `handleATTPermission`) or comes later.
        if attAnswerApplicationTask == nil {
            attAnswerApplicationTask = Task {
                let answer = await attAnswer.wait()
                await handleATTAnswered(answer)
            }
        }
        
        return stream
    }
    
    private var initialFlowStarted = false
    private var isAppsflyerStartPending = false
    @MainActor private var isAppsflyerStartDue = true
    private var firstReadTask: Task<Void, Never>?
    private var repeatReadTask: Task<Void, Never>?
    private var firstReadWaitTask: Task<Void, Never>?
    private var hasConfigurationTimedOut = false
    
    private func handleActivation() {
        if configuration?.useDefaultATTRequest == true {
            Task { await requestATT() }
        }
        initialFlow()
    }
    
    private func initialFlow() {
        // Claimed here, before any suspension: an activation that comes while the chain sets the User ID
        // could otherwise reach the start before it is set.
        let startsAppsflyer = claimAppsflyerStart()
        guard !initialFlowStarted else {
            if startsAppsflyer {
                Task {
                    await configureID()
                    await startAppsflyerAndCheckReconfig()
                }
            }
            return
        }
        initialFlowStarted = true
        
        Task {
            await isFirstLaunchInChina() ? chineseFlow(startsAppsflyer: startsAppsflyer) : normalFlow(startsAppsflyer: startsAppsflyer)
        }
    }
    
    /// Only a First launch meets the system network prompt in China; a Repeat launch there takes the same path as elsewhere.
    private func isFirstLaunchInChina() async -> Bool {
        guard AppEnvironment.isChina else { return false }
        // The services configuration sets the launch count that `isFirstLaunch` reads.
        await waitUntilServicesConfigured()
        return configuration?.appSettings.isFirstLaunch == true
    }
    
    /// An activation that gets `false` skips AppsFlyer: the start claimed earlier is still waiting
    /// and clears the flag when its wait ends.
    private func claimAppsflyerStart() -> Bool {
        guard isAppsflyerStartPending == false else { return false }
        isAppsflyerStartPending = true
        return true
    }
    
    /// Grants the start once from a launch or a return from background until the next `didEnterBackground`,
    /// which makes it due again. Refused while in background: the start stays due for a later activation.
    /// The caller starts the SDK after a hop to the AppsFlyer manager, so the start itself can still land in background.
    @MainActor
    private func takeDueAppsflyerStart() -> Bool {
        guard isAppsflyerStartDue, UIApplication.shared.applicationState != .background else { return false }
        isAppsflyerStartDue = false
        return true
    }
    
    private func normalFlow(startsAppsflyer: Bool) async {
        print("[AppServices] \(Date()) init started...")
        let hadTimedOut = hasConfigurationTimedOut
        
        await configureID()
        
        if startsAppsflyer {
            // Neither `.finished` nor the install request waits for the AppsFlyer start.
            Task {
                await startAppsflyerAndCheckReconfig()
            }
        }
        if configuration?.appSettings.isFirstLaunch == true {
            // On a First launch `.finished` comes only after the ATT answer, in both modes.
            _ = await attAnswer.wait()
        }
        
        // Schedule the install request first because the First read may wait for it.
        handleAttributionInstall()
        await firstRead()
        await waitForRemoteConfigUpdateOfFirstRead()
        await signForConfigurationFinish()
        
        // The pass during which the configuration timed out has the timer's line instead.
        if hasConfigurationTimedOut == hadTimedOut {
            print("[AppServices] \(Date()) ⏱️ init finished...")
        }
    }
    
    /// A First launch in China. `.finished` comes from the restart that `handleATTAnswered` schedules.
    private func chineseFlow(startsAppsflyer: Bool) async {
        await configureID()
        if startsAppsflyer {
            await startAppsflyerAndCheckReconfig()
        }
    }
    
    /// Timeout ends the First read's wait and the wait for its Remote Config update.
    /// The First read still completes before `.finished`.
    private func startConfigurationTimer() {
        // No configuration on the test-environment path: it sends `.finished` itself.
        guard let timeout = configuration?.configurationTimeout, isConfiguredSend == false else { return }
        
        Task {
            try? await Task.sleep(nanoseconds: UInt64(timeout) * 1_000_000_000)
            guard isConfiguredSend == false else { return }
            // No suspension between these: each of the two waits is either refused by the flag or ended here.
            hasConfigurationTimedOut = true
            firstReadWaitTask?.cancel()
            endWaitForRemoteConfigUpdateOfFirstRead()
            print("[AppServices] \(Date()) ⏱️ init timeout after \(timeout) seconds")
            await firstRead()
            await signForConfigurationFinish()
        }
    }
    
    /// Shares one First read per attempt. A `.noInternet` result leaves UserInfo unchanged.
    private func firstRead() async {
        // Store the task before suspending to prevent duplicate First reads.
        if firstReadTask == nil {
            firstReadTask = Task { await handleAttributionFinish(isUpdated: false) }
        }
        await firstReadTask?.value
    }
    
    func reconfigure() async {
        await firstRead()
        handleAttributionInstall()
        
        let attempt = launchSteps.attempt
        await remoteConfigManager?.updateRemoteConfig([:]) { [weak self] in
            guard let self else { return }
            Task {
                await self.remoteConfigManager?.configure(
                    self.configuration?.remoteConfigDataSource.allConfigs ?? []
                ) {
                    Task {
                        let error = await self.remoteConfigManager?.remoteError
                        await AppServicesStatus.shared.updateStatus(.completed(error), for: .remoteConfig)
                        await self.endLaunchStep(.remoteConfigLoaded, error: error, of: attempt)
                    }
                }
            }
        }
        await waitForRemoteConfigUpdateOfFirstRead()
        await signForConfigurationFinish()
    }
    
    private func checkIfReconfigNeeded() async {
        if shouldReconfigure && handledNoInternetAlert {
            shouldReconfigure = false
            // A new attempt: the restart after `.noInternet` reads anew.
            firstReadTask = nil
            launchSteps.beginAttempt()
            await reconfigure()
        }
    }
    
    private func startAppsflyerAndCheckReconfig() async {
        _ = await attAnswer.wait()
        if await isFirstLaunchInChina() {
            // No start before the restart; once the restart has begun, this returns at once.
            await waitUntilChinaDelayOver()
        }
        isAppsflyerStartPending = false
        
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [weak self] in
                if await self?.appsflyerManager?.getCustomerUserID() != nil {
                    // Taken last: without a User ID the start stays due, and an activation with no start due still checks for the restart below.
                    await self?.startAppsflyerIfDue()
                } else {
                    await self?.sentryManager?.log(NSError(domain: "appservices.appsflyer.noCustomerUserID", code: 1001))
                }
            }
            group.addTask { [weak self] in
                await self?.checkIfReconfigNeeded()
            }
        }
    }
    
    private func startAppsflyerIfDue() async {
        guard await takeDueAppsflyerStart(), let appsflyerManager else { return }
        appsflyerSession.startBegan()
        do {
            try await appsflyerManager.startAppsflyer()
            appsflyerSession.startEnded(error: nil)
        } catch {
            appsflyerSession.startEnded(error: error)
        }
    }
    
    private func configureID() async {
        await waitUntilServicesConfigured()
        
        let savedIDFV = await AttributionManager.shared.installResultData?.idfv
        let uuid = await AttributionManager.shared.savedUserUUID
        
        let id: String?
        // The ID is read only when it is chosen: reading it can store it on the device.
        if savedIDFV == nil, let uuid {
            id = uuid
        } else {
            id = await AttributionManager.shared.uniqueUserID
        }
        if let id, id != "" {
            guard !idConfigured else {
                return
            }
            
            print("[AppServices] UserID = \(id)")
            
            idConfigured = true
            await appsflyerManager?.setCustomerUserID(id)
            await purchaseManager?.setUserID(id)
            await facebookManager?.setUserID(id)
            await firebaseManager?.configure(id: id)
            sentryManager?.setUserID(id)
            await analyticsManager?.setUserID(id)
            remoteConfigManager?.configure(configuration?.remoteConfigDataSource.allConfigs ?? []) {
                Task {
                    let error = self.remoteConfigManager?.remoteError
                    await AppServicesStatus.shared.updateStatus(.completed(error), for: .remoteConfig)
                    // Counts for the first attempt: the manager began its first load when it was created, before any restart.
                    await self.remoteConfigDidLoad(error: error, of: LaunchSteps.initialAttempt)
                }
            }
        }
    }
    
    /// Check and request share one main-actor turn: the system shows the ATT window only to an active app;
    /// requested while inactive it returns "not determined" at once and shows nothing.
    @MainActor
    private func requestATTWindowIfActive(onStatus: @escaping @Sendable (ATTrackingManager.AuthorizationStatus) -> Void) -> Bool {
        guard isAppActive() else { return false }
        ATTrackingManager.requestTrackingAuthorization(completionHandler: onStatus)
        return true
    }
    
    @MainActor
    private func isAppActive() -> Bool {
        return UIApplication.shared.applicationState == .active
    }
    
    private func requestATT() async {
        let status = ATTrackingManager.trackingAuthorizationStatus
        if status != .notDetermined {
            await sendATTProperty(answer: status == .authorized)
            // Answered while our request is in flight: the activation can beat the system callback.
            await proposeATTAnswer(status, from: isATTRequestInFlight ? .statusReread : .determinedStatus)
        } else if
            await isAppActive(),
            await attAnswer.accepted == nil,
            isATTRequestInFlight == false   // Last: no suspension until `startATTRequest` sets the flag.
        {
            await startATTRequest()
        }
    }
    
    /// Requests the ATT window. The system does not always deliver the answer through its callback,
    /// so the status is also re-read every 0.5 s; after 5 s the ATT answer is No answer.
    private func startATTRequest() async {
        isATTRequestInFlight = true
        
        let asked = await requestATTWindowIfActive { status in
            Task { await self.proposeATTAnswer(status, from: .systemCallback) }
        }
        guard asked else {
            // An activation may have been skipped while the flag was set.
            // Retry if the app is already active.
            isATTRequestInFlight = false
            if await isAppActive() {
                await requestATT()
            }
            return
        }
        
        let pollInterval: UInt64 = 500_000_000   // 0.5 s
        let pollCount = 10                       // 10 × 0.5 s = the 5 s limit
        
        Task {
            for _ in 1...pollCount {
                try? await Task.sleep(nanoseconds: pollInterval)
                guard await attAnswer.accepted == nil else { return }
                let status = ATTrackingManager.trackingAuthorizationStatus
                if status != .notDetermined {
                    await proposeATTAnswer(status, from: .statusReread)
                    return
                }
            }
            await proposeATTAnswer(.notDetermined, from: .timeout)
        }
    }
    
    /// The only way an ATT answer gets into the framework, in both modes. What follows an accepted
    /// answer is done by the task `configureAll` starts.
    func proposeATTAnswer(_ status: ATTrackingManager.AuthorizationStatus, from source: ATTAnswer.Source) async {
        if await attAnswer.accept(status, from: source) {
            isATTRequestInFlight = false
        }
    }

    /// Returns once `handleATTAnswered` has run; at once if the framework is not started yet.
    /// On a First launch in China that only schedules the delayed restart of the configuration; the restart is not awaited.
    func waitUntilATTAnswerApplied() async {
        await attAnswerApplicationTask?.value
    }

    /// Facebook and the other managers exist only once the services are configured.
    /// Returns at once before the start and on the test-environment path: there is no such task there.
    private func waitUntilServicesConfigured() async {
        await servicesConfigurationTask?.value
    }
    
    enum ConsentChange {
        case doNotSellOrShare(Bool)
        case adConsent(GDPRConsent)
    }
    
    /// One chain for both consents: side by side, changes could leave AppsFlyer, Firebase and the attribution manager
    /// with different values or reorder the /consent requests.
    func applyConsentChange(_ change: ConsentChange) async {
        // Ahead of the `isConfigured` check, so a UI test run never stops here; it must not send /consent or leave a test value for a later launch.
        guard ProcessInfo.processInfo.environment["xctest_skip_config"] == nil else { return }
        guard isConfigured else {
            switch change {
            case .doNotSellOrShare:
                assertionFailure("Set the launch value through AppConfigurationProtocol.ccpaConsent: setCCPAConsent(_:) applies only changes made after startAppServices has returned.")
            case .adConsent:
                assertionFailure("Set the launch value through AppConfigurationProtocol.gdprConsent: setGDPRConsent(_:) applies only changes made after startAppServices has returned.")
            }
            return
        }
        let previous = consentChangeTask
        let task = Task {
            await previous?.value
            // `configureServices` gives Firebase and the attribution manager the launch value: a change applied before it would be lost or replaced.
            await waitUntilServicesConfigured()
            switch change {
            case .doNotSellOrShare(let isOn):
                await appsflyerManager?.setDoNotSellOrShare(isOn)
                await firebaseManager?.setDoNotSellOrShare(isOn)
                await AttributionManager.shared.setDoNotSellOrShare(isOn)
            case .adConsent(let consent):
                await appsflyerManager?.setAdConsent(isAdUserDataGranted: consent.isAdUserDataGranted,
                                                     isAdPersonalizationGranted: consent.isAdPersonalizationGranted)
                await firebaseManager?.setAdConsent(isAdUserDataGranted: consent.isAdUserDataGranted,
                                                    isAdPersonalizationGranted: consent.isAdPersonalizationGranted)
                await AttributionManager.shared.setAdConsent(isAdUserDataGranted: consent.isAdUserDataGranted,
                                                             isAdPersonalizationGranted: consent.isAdPersonalizationGranted)
            }
        }
        consentChangeTask = task
        await task.value
    }

    /// Also after a failed load. The manager keeps a single load callback: a second `configure` call would replace it.
    private func remoteConfigDidLoad(error: Error?, of attempt: Int) async {
        launchSteps.end(.remoteConfigLoaded, error: error, of: attempt)
        isRemoteConfigLoaded = true
        remoteConfigLoadWaiters.forEach { $0.resume() }
        remoteConfigLoadWaiters.removeAll()
        await endFirstReadWaitIfReady()
    }

    /// Not the end of `installRequestTask`, which can last until a saved purchase is sent.
    /// `hasInstallRequestEnded` is never cleared: only the First read's wait reads it.
    private func installRequestDidEnd(error: Error?, of attempt: Int) async {
        launchSteps.end(.attributionServerHandled, error: error, of: attempt)
        hasInstallRequestEnded = true
        await endFirstReadWaitIfReady()
        // For a response that comes after the First read, which does not always wait for this request.
        handlePossibleAttributionUpdate()
    }

    /// The First read goes now, not at its next poll, which can be the timer.
    private func endFirstReadWaitIfReady() async {
        if let wait = firstReadWaitTask, await isFirstReadReady() {
            wait.cancel()
        }
    }

    /// On a First launch outside China the First read is ready only once the install request has ended, also when AppsFlyer named a network: only the server's answer says whether the install is IPAT.
    private func isFirstReadReady() async -> Bool {
        guard isRemoteConfigLoaded else { return false }
        // A Repeat launch waits for the load alone: the install request and new conversion data come only after the ATT answer, which `.finished` does not wait for there.
        guard configuration?.appSettings.isFirstLaunch == true else { return true }
        if await appsflyerManager?.hasConversionDataBeenReceived() == false { return false }
        // On a First launch in China `reconfigure` starts the install request only after the First read: a wait for it would last until the timeout.
        return hasInstallRequestEnded || AppEnvironment.isChina
    }

    private func waitUntilRemoteConfigLoaded() async {
        guard isRemoteConfigLoaded == false else { return }
        await withCheckedContinuation { remoteConfigLoadWaiters.append($0) }
    }

    private var canDelayFinished: Bool {
        hasConfigurationTimedOut == false && isConfiguredSend == false
    }

    private func remoteConfigUpdateDidEnd(error: Error?, isFirstRead: Bool, of attempt: Int) {
        launchSteps.end(.remoteConfigUpdated, error: error, of: attempt)
        guard isFirstRead else { return }
        isFirstReadRemoteConfigUpdateInFlight = false
        endWaitForRemoteConfigUpdateOfFirstRead()
    }

    private func endWaitForRemoteConfigUpdateOfFirstRead() {
        firstReadRemoteConfigUpdateWaiters.forEach { $0.resume() }
        firstReadRemoteConfigUpdateWaiters.removeAll()
    }

    /// On a First launch, waits for the Remote Config update the First read started, so a successful one has its values in before `.finished`.
    /// Returns also when it failed or the configuration timed out; at once on a Repeat launch, with no such update in flight, or once `.finished` is out.
    private func waitForRemoteConfigUpdateOfFirstRead() async {
        guard configuration?.appSettings.isFirstLaunch == true, canDelayFinished, isFirstReadRemoteConfigUpdateInFlight else { return }
        await withCheckedContinuation { firstReadRemoteConfigUpdateWaiters.append($0) }
    }

    private func chinaDelayDidEnd() {
        isChinaDelayOver = true
        chinaDelayWaiters.forEach { $0.resume() }
        chinaDelayWaiters.removeAll()
    }

    /// Returns once `reconfigureAfterATT` has begun: the delay that `handleATTAnswered` schedules is over.
    /// Only for a First launch in China: on any other Launch nothing ends this wait.
    private func waitUntilChinaDelayOver() async {
        guard isChinaDelayOver == false else { return }
        await withCheckedContinuation { chinaDelayWaiters.append($0) }
    }

    private func attributionDidRead() {
        isAttributionRead = true
        attributionReadWaiters.forEach { $0.resume() }
        attributionReadWaiters.removeAll()
    }

    /// Returns once a read of attribution with `isUpdated: false` has run to its end; at once after that.
    /// A read that ends with `.noInternet` (China, First launch) does not count: the wait lasts until the retry reads.
    private func waitUntilAttributionRead() async {
        guard isAttributionRead == false else { return }
        await withCheckedContinuation { attributionReadWaiters.append($0) }
    }

    /// Ended only by `signForConfigurationFinish`. The test-environment path sends `.finished` without it and reads no attribution, so nothing waits here on it.
    private func waitUntilFinishedSent() async {
        guard isConfiguredSend == false else { return }
        await withCheckedContinuation { finishedWaiters.append($0) }
    }

    private func handleATTAnswered(_ answer: ATTAnswer) async {
        launchSteps.endForProcess(.attConcentGiven, error: answer.error)
        await waitUntilServicesConfigured()
        
        let status = answer.status
        let error = answer.error
        // A status determined before the check is not an answer the human has just given.
        if answer.source != .determinedStatus {
            await sendAttEvent(answer: status == .authorized)
        }
        await AppServicesStatus.shared.updateStatus(.completed(error), for: .att_consent)
        if await isFirstLaunchInChina() {
            await sendConfigurationDelayed(status: [:])
            
            networkMonitor.monitorInternetChanges { isConnected in
                print("[AppServices] 🌐 Network is connected:", isConnected)
                guard isConnected else {
                    return
                }
                
                Task{
                    await self.reconfigureAfterATT(status, error: error)
                }
            }
            
            DispatchQueue.global().asyncAfter(deadline: .now() + 6) { [weak self] in
                Task {
                    await self?.reconfigureAfterATT(status, error: error)
                }
            }
        } else {
            await sendConfigurationStarted(status: [:])
            startConfigurationTimer()
            await facebookManager?.configureATT(isAuthorized: status == .authorized)
        }
    }
    
    func reconfigureAfterATT(_ status: ATTrackingManager.AuthorizationStatus, error: Error? = nil) async {
        // The 6 s limit and every "connected" report of the network monitor call this: the first call restarts.
        guard isChinaDelayOver == false else { return }
        launchSteps.beginAttempt()
        // Before `reconfigure`: its read of attribution waits for the conversion data of the AppsFlyer start this opens.
        chinaDelayDidEnd()
        await sendConfigurationStarted(status: [:])
        // From the restart, not from the ATT answer: the delay of up to 6 s would use the timeout up.
        startConfigurationTimer()
        // Before `reconfigure`: the flags do not wait for its read of attribution.
        await facebookManager?.configureATT(isAuthorized: status == .authorized)
        await reconfigure()
        await AppServicesStatus.shared.updateStatus(.completed(error), for: .att_consent)
    }
}

// MARK: Attribution Start
extension AppService {
    
    func handleAttributionInstall() {
        // Keep the task active until the send of a saved purchase ends to prevent duplicate requests.
        guard installRequestTask == nil else { return }
        installRequestTask = Task {
            _ = await attAnswer.wait()
            await waitUntilRemoteConfigLoaded()
            await sendInstallRequest()
            installRequestTask = nil
        }
    }
    
    private func sendInstallRequest() async {
        let attempt = launchSteps.attempt
        let installPath = "/install-application"
        let purchasePath = "/subscribe"
        let tokensPath = "/tokens"
        
        
        let installURLPath = await (InternalRemoteConfig.install_server_path.internalPayload?.first?.value as? String) ?? ""
        let purchaseURLPath = await (InternalRemoteConfig.purchase_server_path.internalPayload?.first?.value as? String) ?? ""
        if installURLPath != "" && purchaseURLPath != "" {
            let attributionConfiguration = AttributionConfigURLs(installServerURLPath: installURLPath,
                                                                 purchaseServerURLPath: purchaseURLPath,
                                                                 installPath: installPath,
                                                                 purchasePath: purchasePath,
                                                                 tokensPath: tokensPath)
            
            await AttributionManager.shared.configureURLs(config: attributionConfiguration)
        } else {
            if let serverDataSource = configuration?.attServerData {
                let installURLPath = serverDataSource.installPath
                let purchaseURLPath = serverDataSource.purchasePath
                
                let attributionConfiguration = AttributionConfigURLs(installServerURLPath: installURLPath,
                                                                     purchaseServerURLPath: purchaseURLPath,
                                                                     installPath: installPath,
                                                                     purchasePath: purchasePath,
                                                                     tokensPath: tokensPath)
                
                await AttributionManager.shared.configureURLs(config: attributionConfiguration)
            } else {
                assertionFailure()
            }
        }
        
        _ = await AttributionManager.shared.syncOnAppStart { error in
            await AppServicesStatus.shared.updateStatus(.completed(error), for: .attribution)
            await self.installRequestDidEnd(error: error, of: attempt)
        }
    }
}

// MARK: Attribution finished
extension AppService {
    func handleAttributionFinish(isUpdated: Bool) async {
        let attempt = launchSteps.attempt
        let isInternetError = await checkIsNoInternetError()
        
        if isInternetError && checkIsNoInternetHandledOrIgnored() == false && isUpdated == false {
            shouldReconfigure = true
            emit(.noInternet)
            initialFlowStarted = false
            return
        }
        
        if isUpdated == false {
            await waitUntilFirstReadIsReady()
        }
        
        let result = await getAttributionResult()
        
        var attributionDict: [String: String] = ["network": result.network.rawValue]
        if let isIPAT = result.isIPAT {
            attributionDict["ipat"] = String(isIPAT)
        }
        if result.userAttribution.isEmpty == false {
            attributionDict += result.userAttribution
        }
        
        let currentUserInfo = getUserInfo()
        
        if currentUserInfo == nil || currentUserInfo?.userSource != result.network || currentUserInfo?.isIPAT != result.isIPAT {
            // Taken at the write: a non-organic value written after `.finished` needs `.updated`; an earlier one is there when `.finished` is sent.
            let reportsUpdate = isConfiguredSend
            setUserInfo(UserInfo(userSource: result.network, isIPAT: result.isIPAT, attrInfo: result.userAttribution))
            if result.network == .organic {
                // For an organic user only a newly known or changed IPAT flag reaches Remote Config, and it never brings `.updated`.
                let changedIPAT = result.isIPAT != currentUserInfo?.isIPAT ? result.isIPAT : nil
                if isUpdated, changedIPAT != nil {
                    await sendUserAttributionUpdate(userAttribution: attributionDict)
                } else {
                    await sendUserAttribution(userAttribution: attributionDict, status: launchStatus)
                }
                
                await updateRemoteConfig(changedIPAT.map { ["ipat": String($0)] } ?? [:], isFirstRead: isUpdated == false, of: attempt)
            } else {
                if isUpdated {
                    await sendUserAttributionUpdate(userAttribution: attributionDict)
                } else {
                    await sendUserAttribution(userAttribution: attributionDict, status: launchStatus)
                }
                if reportsUpdate {
                    emit(.updated(attributionDict))
                }
                
                await updateRemoteConfig(attributionDict, isFirstRead: isUpdated == false, of: attempt)
            }
        } else {
            // Nothing changed, so no request is made: the step ends without an error.
            launchSteps.end(.remoteConfigUpdated, error: nil, of: attempt)
            Task {
                let error = remoteConfigManager?.remoteError
                await AppServicesStatus.shared.updateStatus(.completed(error), for: .remoteConfig)
            }
        }
        
        if isUpdated == false {
            attributionDidRead()
        }
    }
    
    /// `isFirstReadRemoteConfigUpdateInFlight` is set before the request is made: its completion cannot come first and leave the flag set.
    private func updateRemoteConfig(_ properties: [String: String], isFirstRead: Bool, of attempt: Int) async {
        guard let remoteConfigManager else { return }
        if isFirstRead {
            isFirstReadRemoteConfigUpdateInFlight = true
        }
        await remoteConfigManager.updateRemoteConfig(properties) { [weak self] in
            Task {
                let error = await self?.remoteConfigManager?.remoteError
                await AppServicesStatus.shared.updateStatus(.completed(error), for: .remoteConfig)
                await self?.remoteConfigUpdateDidEnd(error: error, isFirstRead: isFirstRead, of: attempt)
            }
        }
    }

    /// Returns also when the read is not ready: at the configuration timeout and once `.finished` is out.
    /// With no ATT answer there is no timer: on a Repeat launch only the end of the load ends the wait.
    /// Before the timeout the load ends first, so its response does not replace the values of the First read's Remote Config update.
    private func waitUntilFirstReadIsReady() async {
        guard canDelayFinished else { return }
        // Poll without a timeout of its own: the configuration timer cancels this task.
        // Ending the waiters of `waitUntilRemoteConfigLoaded()` instead would let the install request go before the load.
        let wait = Task {
            while Task.isCancelled == false, await isFirstReadReady() == false {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        firstReadWaitTask = wait
        await wait.value
        firstReadWaitTask = nil
    }
    
    /// IPAT is not a source: it goes beside whichever source wins.
    func getAttributionResult() async -> (network: UserNetworkSource, isIPAT: Bool?, userAttribution: [String: String]) {
        let deepLinkResult = await appsflyerManager?.getDeeplinkResult() ?? [:]

        let asaResult = await AttributionManager.shared.installResultData
        
        let isASA = (asaResult?.asaAttribution["campaignName"] as? String != nil) ||
        (asaResult?.asaAttribution["campaign_name"] as? String != nil)
        
        var networkSource: UserNetworkSource = .organic
        
        var userAttribution = [String: String]()
        if let networkValue = deepLinkResult["network"] {
            if networkValue == "Full_Access" {
                networkSource = .test_premium
            } else if networkValue.lowercased() == "tiktok_full_access" {
                networkSource = .tiktok_full_access
            } else {
                networkSource = .other(networkValue)
            }
            userAttribution = deepLinkResult
        } else if isASA {
            networkSource = .asa
            userAttribution = asaResult?.asaAttribution ?? [:]
        }
        
        return (networkSource, asaResult?.isIPAT, userAttribution)
    }
}

// MARK: Attrubution Update
extension AppService {
    /// After the first read of attribution, so `.updated` does not come before it, and after `.finished`,
    /// so attribution does not change while `.finished` waits for the Remote Config update of the First read.
    /// One Repeat read at a time: an older read would otherwise write over a newer one or send its `.updated` after it.
    func handlePossibleAttributionUpdate() {
        let previous = repeatReadTask
        repeatReadTask = Task {
            await previous?.value
            await waitUntilAttributionRead()
            await waitUntilFinishedSent()
            await handleAttributionFinish(isUpdated: true)
        }
    }
}

// MARK: Configuration
extension AppService {
    func signForConfigurationFinish() async {
        guard isConfiguredSend == false else { return }
        emit(.finished)
        isConfiguredSend = true
        finishedWaiters.forEach { $0.resume() }
        finishedWaiters.removeAll()
        // Taken here, not in the task: there the state could include steps that ended after `.finished`.
        let status = launchStatus
        Task {
            await sendConfigurationFinished(status: status)
        }
        initialFlowStarted = false
    }
}

// MARK: Launch steps
extension AppService {
    private var launchStatus: [String: String] {
        var status = launchSteps.status
        status["appsflyerSession"] = appsflyerSession.value
        return status
    }
    
    private func endLaunchStep(_ step: LaunchStep, error: Error?, of attempt: Int) {
        launchSteps.end(step, error: error, of: attempt)
    }
    
    /// Conversion data describe the install: a fact of the process.
    private func conversionDataDidArrive() {
        launchSteps.endForProcess(.appsflyerWeb2AppHandled, error: nil)
        handlePossibleAttributionUpdate()
    }

    /// A failure holds only for the attempt it comes in: a later AppsFlyer start can still bring the data.
    private func conversionDataDidFail(_ error: Error) {
        launchSteps.end(.appsflyerWeb2AppHandled, error: error, of: launchSteps.attempt)
    }
}

// MARK: Support
extension AppService {
    func checkIsNoInternetHandledOrIgnored() -> Bool {
        guard AppEnvironment.isChina else {
            return true
        }
        
        guard configuration?.appSettings.isFirstLaunch == true else {
            return true
        }
        
        let noInternetCanBeShown = !handledNoInternetAlert
        guard noInternetCanBeShown else {
            return true
        }
        
        return false
    }
    
    func checkIsNoInternetError() async -> Bool {
        let attrError = await AttributionManager.shared.installError
        let remoteError = remoteConfigManager?.remoteError
        return attrError != nil && remoteError != nil
    }
}

extension AppService {
    public func getDeepLinkInfo(timeout: Double) async throws -> AppfslyerConversionInfo? {
        return try await appsflyerManager?.getDeepLinkInfo(timeout: timeout)
    }
}

// MARK: Purchases
extension AppService {
    func sendPurchaseToServer(_ details: OfferingTransaction) async {
        let attributionModel = AttributionPurchaseModel(details)
        await AttributionManager.shared.syncPurchase(data: attributionModel)
    }
    
    func sendPurchaseToFB(_ purchase: OfferingTransaction) async {
        guard facebookManager != nil else {
            return
        }
        
        let isTrial = purchase.skProduct!.subscription?.introductoryOffer != nil
        let trialPrice = CGFloat(NSDecimalNumber(decimal: purchase.skProduct!.subscription?.introductoryOffer?.price ?? 0).floatValue)
        let price = CGFloat(NSDecimalNumber(decimal: purchase.skProduct!.price).floatValue)
        let currencyCode = purchase.skProduct!.priceFormatStyle.currencyCode
        let analData = FacebookPurchaseData(isTrial: isTrial,
                                            subcriptionID: purchase.skProduct!.id,
                                            trialPrice: trialPrice, price: price,
                                            currencyCode: currencyCode)
        await self.facebookManager?.sendPurchaseAnalytics(analData)
    }
    
    func sendPurchaseToAF(_ purchase: OfferingTransaction) async {
        guard appsflyerManager != nil else {
            return
        }
        
        let isTrial = purchase.skProduct!.subscription?.introductoryOffer != nil
        if isTrial {
            await self.appsflyerManager?.logTrialPurchase()
        }
    }
    
    private func handleFCMTokenUpdate(_ notification: Notification) {
        if let userInfo = notification.userInfo {
            if let userId = userInfo["userId"] as? String {
                Task {
                    await sendFCMTokenIfAvailable(userId:userId)
                }
            }
        }
    }
    
    private func sendFCMTokenIfAvailable(userId: String) async {
        guard let fcmToken = await FirebaseService.shared.fcmToken else {
            return
        }
        
        let localization = Locale.current.identifier
        await AttributionManager.shared.checkAndSendSavedFCMToken(fcmToken: fcmToken, userId: userId, localization: localization) { result in
            print("[AppServices] FCM token sent successfully - \(result)")
        }
        self.emit(.fcmToken(fcmToken))
    }
    
}
