# AppServices iOS Framework

A comprehensive Swift Package Manager framework that integrates multiple essential services for iOS mobile app development, providing analytics, attribution, subscriptions, remote configuration, error tracking, and more.

## 🚀 Features

### Core Services
- **📊 Analytics** - Amplitude integration for user behavior tracking
- **🎯 Attribution** - AppsFlyer integration for marketing attribution
- **💰 Subscriptions** - StoreKit 2 wrapper for in-app purchases and subscriptions
- **⚙️ Remote Configuration** - Amplitude Experiment integration
- **🐛 Error Tracking** - Sentry integration for crash reporting and error monitoring
- **🔒 App Attestation** - iOS App Attest service integration for app integrity verification
- **📱 Facebook Integration** - Facebook SDK integration for social attribution
- **🌐 Custom Attribution Management** - Custom attribution tracking and server communication

### Key Capabilities
- **Unified Service Management** - Single entry point for all integrated services
- **Async/Await Support** - Modern Swift concurrency throughout the framework
- **Automatic Configuration** - Streamlined setup with protocol-based configuration
- **Network Monitoring** - Built-in network connectivity monitoring
- **ATT Compliance** - App Tracking Transparency integration
- **Service Status Monitoring** - Real-time status tracking for all services

## 📋 Requirements

- iOS 15.0+
- Swift 5.10+
- Xcode 14.0+

## 📦 Installation

### Swift Package Manager

Add AppServices to your project using Swift Package Manager:

1. In Xcode, go to **File** → **Add Package Dependencies**
2. Enter the repository URL - https://github.com/gitframework31/AppServices.git
3. Select the version you want to use
4. Choose the products you need:
   - `AppServices` (main framework)
   - Individual service modules as needed

Alternatively, add it to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/gitframework31/AppServices.git", from: "2.0.0")
]
```

### Available Products

The framework is modular - you can import individual services or the complete framework:

```swift
// Complete framework
import AppServices

// Individual services
import AmplitudeService
import AppsflyerService
import FacebookService
import RemoteConfigService
import AttributionService
import SentryService
import SubscriptionService
import AttestService
```

## ⬆️ Migrating from 1.x to 2.0.0

Version 2.0.0 changes what the launch waits for and when `.finished` and `.updated` come. Raise the package requirement to `from: "2.0.0"`, then check your code against the points below. A launch here is a cold start of the app's process: a return from background is not a new launch.

A reference to `AppfslyerManager.init(config:)` as a function becomes `{ AppfslyerManager(config: $0) }`; direct calls of the initializer do not change.

### `handleATTPermission(_:)` with `useDefaultATTRequest = false`

- Call `handleATTPermission(_:)` at every launch. It is not a notification about a change of the ATT permission: it passes the ATT answer, and the launch waits for it with no time limit. Without the call `.finished` never comes on the first launch; on later launches `.finished` comes, but AppsFlyer does not start and the install request is not sent.
- If the app does not show the ATT window at this launch, pass `ATTrackingManager.trackingAuthorizationStatus`: the user's earlier answer or, if there was none, `.notDetermined`, with which the launch goes on without an answer.
- Do not wait for `.finished` to show the ATT window: on the first launch `.finished` itself waits for the answer. The order is the consent screen, the ATT window, then `handleATTPermission(_:)`; the code is in [Ad Consent (GDPR)](#ad-consent-gdpr).
- Only the first ATT answer of a launch counts: a second call in the same launch is ignored.

### `useDefaultATTRequest = true`

The framework shows the ATT window and gives the user 5 seconds; if the system already has the status, there is no window and the answer is taken at once. On the first launch `.finished` comes after the answer, or after these 5 seconds without one, at the latest about 5 seconds plus `configurationTimeout` after the window appears. On a first launch in China the framework also waits for the network for up to 6 seconds after the answer, and only then counts `configurationTimeout`.

### Launch timing

- `configurationTimeout` now takes effect and counts from the ATT answer; on a first launch in China, from the end of the wait for the network. The install request and the AppsFlyer start now wait for the ATT answer.
- On the first launch `.finished` can come later than in 1.x. Outside China 1.x sent it no later than 6 seconds after `startAppServices`, whatever `configurationTimeout` said; now the limit is `configurationTimeout` after the ATT answer (in China, after the wait for the network).
- On later launches `.finished` waits for this launch's Remote Config load to succeed or fail, not for the ATT answer. After a successful load, config values read on `.finished` are from this launch, except those set with `updateValue(_:)` or marked `stickyBucketed`. The ATT answer starts `configurationTimeout`, which can end the wait earlier; without an ATT answer there is no such limit.

### Attribution

- On `.finished` the attribution from the data the framework already has is written, also when `.finished` comes because `configurationTimeout` ran out: read it with `getUserInfo()` on this signal. The exception is a `.finished` that follows `.noInternet`.
- `.updated` can come more than once per launch, and each one carries the whole attribution dictionary.

### IPAT

`UserNetworkSource.ipat` is gone. IPAT is now a flag beside the source: `UserInfo.isIPAT` and `UserInfo.confidentIPAT`. `isIPAT` is `nil` until a read of attribution has taken the attribution server's answer, which can be later than `.finished`.

- Replace `userInfo.userSource == .ipat` with one of 2 checks. `userInfo.confidentIPAT` is `true` also while the server has not answered. `userInfo.isIPAT == true` needs the server's confirmation: use it if the app saves the result or changes settings by it. An organic user gets no `.updated` when the flag comes later, so read the flag from `getUserInfo()` when you need it, for example before a paywall, rather than only keeping the value from `.finished`.
- `UserInfo.init` has a new `isIPAT` argument with no default value. An app that writes its own `UserInfo` with `setUserInfo(_:)` passes `true`, with the user's source in `userSource`, where it set `.ipat` as the source; `false` for a user who is not IPAT; and `nil` only when this is not known: with `nil`, `confidentIPAT` is `true`. At its next read of attribution the framework replaces this value if its own source or flag differs.
- Both checks ignore the AppsFlyer network, which took precedence over IPAT in 1.x. To keep that, add `&& (userInfo.userSource == .organic || userInfo.userSource == .asa)` to `userInfo.isIPAT == true`. One difference remains: the result is also `true` when AppsFlyer itself names `Apple Search Ads`.
- Remote Config no longer gets `network` = `ipat`; once the server has answered, it gets the user property `ipat` (`"true"` or `"false"`). Add `ipat` = `true` to segments with `network` = `ipat` as an alternative (OR) condition, and keep the old one while older app versions are in use: their users still have `network` = `ipat` and no `ipat` property. The new condition also takes users with an AppsFlyer network, whom 1.x counted under their network.
- Amplitude gets the same change: the user property `network` and the `network` parameter of `framework_attribution` are no longer `ipat`; use `ipat` instead.

### Firebase consent

At every launch Firebase now gets `granted` for `ad_storage`, `ad_user_data` and `ad_personalization` unless the app passes otherwise, also for users in the EEA, the United Kingdom and Switzerland; 1.x made no such call. To deny `ad_user_data` and `ad_personalization`, return refusals in `gdprConsent`; to deny all 3, return `doNotSellOrShare: true` in `ccpaConsent`: see [Ad Consent (GDPR)](#ad-consent-gdpr) and [Do Not Sell or Share My Personal Information (CCPA)](#do-not-sell-or-share-my-personal-information-ccpa).

## 🛠 Configuration

### 1. Create Configuration Object

Implement the [`AppConfigurationProtocol`](Sources/AppServices/Protocols/AppService/AppConfigurationProtocol.swift) to provide your app's configuration:

```swift
import AppServices

struct AppCoreConfiguration: AppConfigurationProtocol {
    var sentryConfigDataSource: (any AppServices.SentryDataSourceProtocol)? = SentryDataSource()
    var attServerData: any AttributionDataProtocol = AppAttDataSource()
    var appSettings: AppSettingsProtocol = AppSettings()
    var remoteConfigDataSource: any AppRemoteConfigProtocol = AppRemoteConfigDataSource()
    var amplitudeDataSource: any AnalyticsConfigurationProtocol = AppAnalyticsDataSource()
    var useDefaultATTRequest = true
    var paywallDataSource: any AppPaywallDataProtocol = AppPaywallDataSource()
    var ccpaConsent: CCPAConsent { PrivacySettings.ccpaConsent }   // see "Do Not Sell or Share My Personal Information (CCPA)"
    var gdprConsent: GDPRConsent? { PrivacySettings.gdprConsent }  // see "Ad Consent (GDPR)"
}
```

### 2. Implement App Settings

Create your app settings by implementing [`AppSettingsProtocol`](Sources/AppServices/Protocols/AppService/AppSettingsProtocol.swift):

```swift
class AppSettings: AppSettingsProtocol {
    var appID: String { return "your-app-id" }
    var appsFlyerKey: String { return "your-appsflyer-key" }
    var attributionServerSecret: String { return "your-attribution-secret" }
    var subscriptionsSecret: String { return "your-subscription-secret" }
    var amplitudeSecret: String { return "your-amplitude-key" }
    var amplitudeDeploymentKey: String { return "your-deployment-key" }
    
    var launchCount: Int {
        get { UserDefaults.standard.integer(forKey: "launch_count") }
        set { UserDefaults.standard.set(newValue, forKey: "launch_count") }
    }
}
```

## 🚀 Usage

### Basic Setup

Initialize AppServices in your [`AppDelegate`](Sources/AppServices/AppServiceMain/AppServiceProtocol.swift):

```swift
import AppServices
import UIKit

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    
    func application(_ application: UIApplication, 
                    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        
        Task {
            let stream = await AppService.shared.startAppServices(application, launchOptions, AppCoreConfiguration())
            for await status in stream {
                print("StreamListener: \(status)")
                switch status {
                case .finished:
                    await AppCoreManager.shared.finished(result: status)
                case .updated:
                    await AppCoreManager.shared.updated(newResult: status)
                case .noInternet, .fcmToken:
                    break
                }
            }
        }
        
        return true
    }
}

// AppCoreManager's implementation example

class AppCoreManager {
    static var shared = AppCoreManager()
    
    var configurationFinished: Bool = false
    var configurationResult: AppServiceResult?
    
    private init() {}
    
    public func finished(result: AppServiceResult?) async {
        let userInfo = await AppService.shared.getUserInfo()
        print("UserInfo - \(userInfo)")
    
        if userInfo?.userSource == .test_premium {
            // storage?.isPremiumUser = true
        }
        
        configurationResult = result
        configurationFinished = true
    }
    
    public func updated(newResult: AppServiceResult?) async {
        let userInfo = await AppService.shared.getUserInfo()
        if userInfo?.userSource == .test_premium {
            // storage?.isPremiumUser = true
        }
        configurationResult = newResult
    }
}
```

### Handle App Lifecycle Events

```swift
// Handle URL schemes
func application(_ app: UIApplication, 
                open url: URL, 
                options: [UIApplication.OpenURLOptionsKey : Any]) -> Bool {
        Task {
            _ = await AppService.shared.application(app, url, options)
        }
        return true
}

// Handle push notifications
func application(_ application: UIApplication, 
                didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task {
            await AppService.shared.application(application, deviceToken)
        }
}

// Pass the ATT answer. With useDefaultATTRequest = false, call it at every launch: the launch waits for it
func handleATTPermission(_ status: ATTrackingManager.AuthorizationStatus) {
    Task {
        await AppService.shared.handleATTPermission(status)
    }
}

// Handle didReceiveRemoteNotification
func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable : Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
    Task {
        let sendable = SendableUserInfo(value: userInfo)
        await AppService.shared.application(application, sendable, completionHandler)
    }
}
```

### Working with Subscriptions

```swift
import AppServices

// Purchase a subscription
let offering = // your offering object
let result = await AppService.shared.purchase(offering, activeController: viewController)

// Verify premium status
let premiumResult = await AppService.shared.verifyPremium()
if premiumResult?.isPremium == true {
    // User has active subscription
}

// Restore purchases
let restoreResult = await AppService.shared.restore()

// Check all purchases (including lifetime)
let verifyAllResult = await AppService.shared.verifyAll()
```

### Attribution and Deep Links

```swift
// Get deep link information
do {
    let conversionInfo = try await AppService.shared.getDeepLinkInfo(timeout: 10.0)
    // Handle attribution data
} catch {
    print("Failed to get deep link info: \(error)")
}

// Get user attribution info
let userInfo = await AppService.shared.getUserInfo()
print("User source: \(userInfo?.userSource)")

if userInfo?.userSource == .test_premium {
    //do some logic here
}
```

### Do Not Sell or Share My Personal Information (CCPA)

If your app has a "Do Not Sell or Share My Personal Information" switch, the app saves the user's choice itself and gives it to AppServices: the launch value through `ccpaConsent` of the configuration, at every launch, and a change while the app runs through `setCCPAConsent(_:)`.

```swift
// The app keeps the choice where it wants; here, in UserDefaults
enum PrivacySettings {
    static var ccpaConsent: CCPAConsent {
        CCPAConsent(doNotSellOrShare: UserDefaults.standard.bool(forKey: "doNotSell"),
                    limitSensitiveInfo: UserDefaults.standard.object(forKey: "limitSensitiveInfo") as? Bool)
    }
}

// A switch changed: save the choice, then pass the state of every CCPA switch the app has.
// Keep the switches disabled until this returns: calls from separate tasks can reach AppServices in another order.
func ccpaSwitchChanged(doNotSell: Bool, limitSensitiveInfo: Bool?) async {
    UserDefaults.standard.set(doNotSell, forKey: "doNotSell")
    UserDefaults.standard.set(limitSensitiveInfo, forKey: "limitSensitiveInfo")
    await AppService.shared.setCCPAConsent(CCPAConsent(doNotSellOrShare: doNotSell, limitSensitiveInfo: limitSensitiveInfo))
}
```

While `doNotSellOrShare` is `true`, the framework tells each of these to stop passing the user's data to advertising partners:

- **Firebase** - `ad_storage`, `ad_user_data` and `ad_personalization` are `denied`; `analytics_storage` stays `granted`. Otherwise all four are `granted`, except what the user refused on the consent screen (see "Ad Consent (GDPR)").
- **AppsFlyer** - the SDK shares the data with no partner (`setSharingFilterForPartners(["all"])`).
- **Attribution server** - the `consent` field of the install request has `"doNotSellOrShare": true`, next to the GDPR answers if there are any. Once the install is registered, changes go to the server one request at a time: changes made while a request is out wait for it, then only the latest value goes, and only if it differs from the one just sent. The server uses the field to stop its own sharing with ad partners.

`ccpaConsent` defaults to `doNotSellOrShare: false`. A change passed to `setCCPAConsent(_:)` applies until the app is terminated; the next launch starts with what `ccpaConsent` returns. Once the install is registered, changing the launch configuration alone does not update the attribution server, so pass every change of the user's choice to `setCCPAConsent(_:)`.

Call `setCCPAConsent(_:)` only after `startAppServices` has returned: the `AppDelegate` example above starts it in a `Task`, and a call from another `Task` can come first. Such a call is ignored, and in a Debug build it stops the app. In UI tests launched with `xctest_skip_config` every call is ignored, without the stop.

A call with the `doNotSellOrShare` the framework already has (the launch value or the last change) sends nothing to the attribution server. A change the server has not confirmed yet stays on the device, and the framework sends it again later: in the same launch or in a following one.

`CCPAConsent.limitSensitiveInfo` is for a "Limit the Use of My Sensitive Personal Information" switch; pass `nil` when the app has none. The framework accepts it and passes it to no service.

### Ad Consent (GDPR)

In the EEA, the United Kingdom and Switzerland the app asks the user for consent to advertising on a screen of its own. The user gives 2 answers:

- `isAdUserDataGranted` - whether the user's data may be sent to ad services (Google's `ad_user_data`);
- `isAdPersonalizationGranted` - whether the user may be shown personalized ads (Google's `ad_personalization`).

The app saves the answers itself and gives them to AppServices the same way as the CCPA choice: the launch value through `gdprConsent` of the configuration, at every launch, and a change while the app runs through `setGDPRConsent(_:)`.

```swift
// PrivacySettings is the enum from the CCPA section
extension PrivacySettings {
    // nil until the user has answered
    static var gdprConsent: GDPRConsent? {
        guard let adUserData = UserDefaults.standard.object(forKey: "adUserData") as? Bool,
              let adPersonalization = UserDefaults.standard.object(forKey: "adPersonalization") as? Bool else { return nil }
        return GDPRConsent(isAdUserDataGranted: adUserData, isAdPersonalizationGranted: adPersonalization)
    }
}

// The user answered on the consent screen: save the answers, then pass them
func consentAnswered(adUserData: Bool, adPersonalization: Bool) async {
    UserDefaults.standard.set(adUserData, forKey: "adUserData")
    UserDefaults.standard.set(adPersonalization, forKey: "adPersonalization")
    await AppService.shared.setGDPRConsent(GDPRConsent(isAdUserDataGranted: adUserData, isAdPersonalizationGranted: adPersonalization))
}
```

`gdprConsent` defaults to `nil`: GDPR does not apply to the user, or there is no answer yet. Any value, 2 refusals included, marks the user as subject to GDPR, so for everyone else return `nil` and do not call `setGDPRConsent(_:)`. To decide whom to show the screen, use `await AppEnvironment.isEU`: it is `true` when the App Store storefront is in the EEA, the United Kingdom or Switzerland, and `false` when there is no storefront.

With an answer:

- **Firebase** - `ad_user_data` and `ad_personalization` follow the answers, but both stay `denied` while `doNotSellOrShare` is `true`. Without an answer both count as granted. `ad_storage` depends on `doNotSellOrShare` alone.
- **AppsFlyer** - the SDK gets the answers through `setConsentData`, with `isUserSubjectToGDPR: true`. Without an answer it gets nothing.
- **Attribution server** - the `consent` field of the install request has `gdprApplies: true`, `adUserData` and `adPersonalization`. Once the install is registered, a call of `setGDPRConsent(_:)` sends the answers even if they have not changed. Requests go one at a time, with the same queue and retry as Do Not Sell changes: while a request is out, only the latest value waits, and it goes only if it differs from the one just sent.

A change passed to `setGDPRConsent(_:)` applies until the app is terminated; the next launch starts with what `gdprConsent` returns. Once the install is registered, changing the launch configuration alone does not update the attribution server.

Call `setGDPRConsent(_:)` only after `startAppServices` has returned. An earlier call is ignored, and in a Debug build it stops the app. In UI tests launched with `xctest_skip_config` every call is ignored, without the stop.

**First launch.** For the install request and the first start of AppsFlyer to carry the answer, show the consent screen before the ATT window. Set `useDefaultATTRequest` to `false` and keep this order:

```swift
// newConsentAnswer: what the consent screen returned, nil when it was not shown
if let answer = newConsentAnswer {
    // Await it before the ATT request: calls from separate tasks can reach AppServices in another order
    await consentAnswered(adUserData: answer.isAdUserDataGranted, adPersonalization: answer.isAdPersonalizationGranted)
}
let status = await ATTrackingManager.requestTrackingAuthorization()
await AppService.shared.handleATTPermission(status)   // at every launch
```

With `useDefaultATTRequest = false` the app requests ATT itself and calls `handleATTPermission(_:)` at every launch, also for users who see no consent screen. AppsFlyer, the install request and, on the first launch, `.finished` wait for that call.

Firebase starts without waiting for the consent screen or ATT, and without an answer both permissions are granted. To keep them denied until the user answers, return a `GDPRConsent` with 2 refusals for users in the EEA, the United Kingdom and Switzerland.

Do not wait for `.finished` to show the consent screen: on the first launch `.finished` itself waits for the ATT answer. With `useDefaultATTRequest = true` the install request usually leaves before the user answers on the consent screen: the server then gets the answers in a separate request, and AppsFlyer gets them after its first start.

### Service Status Monitoring

```swift
// Check status of all services
let statuses = await AppService.appServicesStatus
for (service, status) in statuses {
    switch status {
    case .completed(let error):
        if let error = error {
            print("\(service) failed: \(error)")
        } else {
            print("\(service) completed successfully")
        }
    case .inProgress:
        print("\(service) is in progress")
    case .notStarted:
        print("\(service) not started")
    }
}
```

### Error Tracking with Sentry

```swift
// Access Sentry service
let sentry = AppService.sentry

// Log custom errors
sentry.log(customError)

// Set user context
sentry.setUserID("user-123")
```

## 🏗 Architecture

### Service Architecture

The framework follows a modular architecture with clear separation of concerns:

```
AppServices (Main Coordinator)
├── AmplitudeService (Analytics)
├── AppsflyerService (Attribution)
├── FacebookService (Social Integration)
├── RemoteConfigService (Configuration)
├── AttributionService (Custom Attribution)
├── SentryService (Error Tracking)
├── SubscriptionService (In-App Purchases)
└── AttestService (App Integrity)
```

### Key Components

- **[`AppService`](Sources/AppServices/AppServiceMain/AppService.swift)** - Main coordinator actor that manages all services
- **[`AppServiceProtocol`](Sources/AppServices/AppServiceMain/AppServiceProtocol.swift)** - Public interface for the framework
- **Configuration Protocols** - Type-safe configuration system
- **Service Managers** - Individual service implementations
- **Models** - Data structures for offerings, analytics, and attribution

### Concurrency Model

The framework is built with Swift's modern concurrency features:
- All public APIs use `async/await`
- Main coordinator is implemented as an `actor` for thread safety
- Service operations run concurrently where possible
- Network operations are properly isolated

## 📚 Dependencies

The framework integrates the following external dependencies:

- **Firebase iOS SDK** (12.0.0+) - Analytics and messaging
- **Facebook iOS SDK** (18.0.0+) - Social features and attribution
- **AppsFlyer Framework** (6.18.1+) - Marketing attribution
- **Amplitude Swift** (1.14.0+) - Analytics and experimentation
- **Amplitude Experiment** (1.13.5+) - A/B testing
- **Sentry Cocoa** (9.0.0+) - Error tracking and performance monitoring

## 🔧 Advanced Configuration

### Custom Remote Config

Implement [`AppRemoteConfigProtocol`](Sources/AppServices/Protocols/RemoteConfig/AppRemoteConfigProtocol.swift) for custom remote configuration:

```swift
struct CustomRemoteConfig: AppRemoteConfigProtocol {
        typealias AppRemoteConfigs = RemoteConfigs
}

enum RemoteConfigs: String, CaseIterable, AppRemoteConfigurable {
        case ab_onboarding
        case minimal_supported_app_version
        
        var key: String { return rawValue }
            
            var defaultValue: String {
            switch self {
            case .minimal_supported_app_version:
                "1.0.0"
            case .ab_onboarding:
                "none"
            }
        }
    
        var stickyBucketed: Bool {
            switch self {
            case .ab_onboarding:
                return false
            default:
                return false
        }
    }
}
```

### Custom Attribution Data

Implement [`AttributionDataProtocol`](Sources/AppServices/Protocols/Analytics/AttributionDataProtocol.swift) for server communication:

```swift
struct AttributionData: AttributionDataProtocol {
    enum AttributionEndpoints: String, AttributionConfigProtocol {
        case installPath: String { return "https://api.yourserver.com/install" }
        case purchasePath: String { return "https://api.yourserver.com/purchase" }
    }
}
```

### Paywall Configuration

Define your subscription offerings using [`AppPaywallDataProtocol`](Sources/AppServices/Protocols/Paywall/AppPaywallDataProtocol.swift):

```swift
class PaywallData: AppPaywallDataProtocol {
    var defaultPaywall: Paywall {
        return Paywall.defaultPaywall
    }
    
    typealias PurchaseGroup = AppPurchaseGroup
    typealias PaywallConfiguration = Paywall
}
```

## 🔒 Privacy & Security

- **ATT Compliance** - Built-in App Tracking Transparency support
- **App Attestation** - iOS App Attest integration for security
- **Data Protection** - Secure handling of user data and attribution information
- **Ad Consent (GDPR)** - Passes the user's advertising consent to Firebase, AppsFlyer and the attribution server

## 🐛 Debugging

### Service Status Monitoring

Monitor individual service status:

```swift
let statuses = await AppService.appServicesStatus
print("Attribution: \(statuses[.attribution] ?? .notStarted)")
print("Subscriptions: \(statuses[.subscription] ?? .notStarted)")
print("Remote Config: \(statuses[.remoteConfig] ?? .notStarted)")
```

### Logging

The framework provides detailed logging through Sentry integration and console output for debugging.

## 🤝 Contributing

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/amazing-feature`)
3. Commit your changes (`git commit -m 'Add amazing feature'`)
4. Push to the branch (`git push origin feature/amazing-feature`)
5. Open a Pull Request

---

**Note**: This framework requires proper configuration of all integrated services (Amplitude, AppsFlyer, Firebase, etc.) with valid API keys and credentials. Ensure you have accounts and API keys for the services you plan to use.
