import Foundation

#if !COCOAPODS
import Experiment
#else
import AmplitudeExperiment
#endif

public class ExperimentManager {
    let client: ExperimentClient
    
    private var fetched = false
    private var savedConfigurables: [any RemoteConfigurable]? = nil
    private var fetchCompletion: (() -> Void)? = nil
    /// `configure` and the end of a load run on different threads: `fetched`, `savedConfigurables` and `fetchCompletion` change under this lock.
    private let loadStateLock = NSLock()
    
    public var allRemoteValues = [String: String]()
    public var remoteError: Error?
    
    init(deploymentKey: String, userInfo: [String: String]) {
        let builder = ExperimentConfigBuilder()
        builder.automaticExposureTracking(false)
        
        let config = builder.build()
        
        client = Experiment.initializeWithAmplitudeAnalytics(
            apiKey: deploymentKey,
            config: config
        )
        
        DispatchQueue.global().async {
            self.fetch(userProperties: userInfo, completion: nil)
        }
    }
    
    func fetch(userProperties: [String: Any]?, completion: (() -> Void)?) {
        var user: ExperimentUser? = nil
        
        if let userProperties {
            let builder = ExperimentUserBuilder()
            builder.userProperties(userProperties)
            
            user = builder.build()
        }
        
        client.fetch(user: user) { client, error in
            // Under the lock `configure` either finds `fetched` set or stores a callback that the first load to end takes here.
            let (savedConfigurables, fetchCompletion) = self.loadStateLock.withLock {
                let waiting = (self.savedConfigurables, self.fetchCompletion)
                self.remoteError = error
                self.fetched = true
                self.savedConfigurables = nil
                self.fetchCompletion = nil
                return waiting
            }
            
            if error == nil, let savedConfigurables {
                self.internalUpdateConfig(client: client, appConfigurables: savedConfigurables)
            }
            
            fetchCompletion?()
            completion?()
        }
    }
    
    func internalUpdateConfig(client: ExperimentClient, appConfigurables: [RemoteConfigurable]) {
        let allKeys = appConfigurables.map { $0.key }
        let configResult = allKeys.reduce(into: [String: String]()) { partialResult, key in
            let configValue = client.variant(key).value ?? ""
            let configPayload = client.variant(key).payload as? [String: String]
            if let configPayload, let payloadValue = configPayload.first?.value {
                partialResult[key] = payloadValue
            } else if configValue != "" {
                partialResult[key] = configValue
            }
        }
        
        allRemoteValues = configResult
    }
}

extension ExperimentManager: RemoteConfigManager {
    public func getValue(forConfig config: RemoteConfigurable) -> String? {
        let value = client.variant(config.key, fallback: Variant(config.defaultValue)).value
        return value
    }
    
    public func getPayload(forConfig config: any RemoteConfigurable) -> [String : Any]? {
        let payload = client.variant(config.key, fallback: Variant(config.defaultValue)).payload as? [String: Any]
        return payload
    }
    
    public func exposure(forConfig config: RemoteConfigurable) {
        client.exposure(key: config.key)
    }
    
    public func updateRemoteConfig(_ userProperies: [String: String], completion: @escaping () -> Void) {
        self.fetch(userProperties: userProperies) {
            completion()
        }
    }
    
    public func configure(_ appConfigurables: [any RemoteConfigurable], completion: @escaping () -> Void) {
        let isLoaded = loadStateLock.withLock {
            if fetched == false {
                savedConfigurables = appConfigurables
                fetchCompletion = completion
            }
            return fetched
        }
        
        if isLoaded {
            self.internalUpdateConfig(client: client, appConfigurables: appConfigurables)
            completion()
        }
    }
}

