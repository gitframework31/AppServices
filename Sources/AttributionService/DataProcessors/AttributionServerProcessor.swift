
import Foundation

public class AttributionServerProcessor {
    let installServerURLPath: String
    let purchaseServerURLPath: String
    let installPath: String
    let purchasePath: String
    let tokensPath: String
    
    init(installServerURLPath: String, purchaseServerURLPath: String, installPath: String, purchasePath: String, tokensPath: String) {
        self.installServerURLPath = installServerURLPath
        self.purchaseServerURLPath = purchaseServerURLPath
        self.installPath = installPath
        self.purchasePath = purchasePath
        self.tokensPath = tokensPath
    }
    
    fileprivate var isSyncingInstall = false
    
    fileprivate var installURL: URL? {
        let urlPath = "\(installServerURLPath)\(installPath)"
        let urlOrNil = URL(string: urlPath)
        return urlOrNil
    }
    
    fileprivate var subscribeURL: URL? {
        let urlPath = "\(purchaseServerURLPath)\(purchasePath)"
        let urlOrNil = URL(string: urlPath)
        return urlOrNil
    }
    
    fileprivate var tokensURL: URL? {
        let urlPath = "\(installServerURLPath)\(tokensPath)"
        let urlOrNil = URL(string: urlPath)
        return urlOrNil
    }
    
    fileprivate var appTransactionURL: URL? {
        let urlPath = "\(installServerURLPath)/app-transaction"
        let urlOrNil = URL(string: urlPath)
        return urlOrNil
    }
    
    fileprivate var consentURL: URL? {
        let urlPath = "\(installServerURLPath)/consent"
        let urlOrNil = URL(string: urlPath)
        return urlOrNil
    }
    
    fileprivate var session: URLSession {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: config)
        return session
    }
    
    fileprivate var waitingSession: URLSession {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        let session = URLSession(configuration: config)
        return session
    }
    
    fileprivate func createRequest(url: URL, body: Data, authToken: String) -> URLRequest {
        var request = URLRequest(url: url)
        
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.addValue("ios", forHTTPHeaderField: "platform")
        request.addValue(authToken, forHTTPHeaderField: "authorization")
        request.httpBody = body
        
        return request
    }
    
    fileprivate func handleServerError() {
        print("""
            [AppServices] 
            \n\n\n
            ==========================
            ATTRIBUTION SERVER DOWN
            ==========================
            \n\n\n
            """)
    }
}

extension AttributionServerProcessor: AttributionServerProcessorProtocol {
    func sendInstallAnalytics(
        parameters: AttributionInstallRequestModel,
        authToken: String,
        isBackgroundSession: Bool = false
    ) async -> (dict:[String: String]?, error:Error?) {
        
        guard let url = installURL,
              let jsonData = try? JSONEncoder().encode(parameters) else {
            print("[AppServices] \n\n\nANALYTICS SEND ERROR\n\n\n")
            return ([:], NSError(domain: "appservices.attribution.internal", code: 400))
        }
        
        guard isSyncingInstall == false else {
            return (nil, nil)
        }

        isSyncingInstall = true
        defer { isSyncingInstall = false }

        let request = createRequest(url: url, body: jsonData, authToken: authToken)
        let taskSession = isBackgroundSession ? waitingSession : session

        do {
            let (data, _) = try await taskSession.data(for: request)
            
            let jsonResult = try? JSONSerialization.jsonObject(with: data) as? [String: NSObject] ?? [:]
            let result = jsonResult?.reduce(into: [String: String]()) {
                $0[$1.key] = "\($1.value)"
            }
            
            return (result, nil)
            
        } catch {
            handleServerError()

            if !taskSession.configuration.waitsForConnectivity {
                return await sendInstallAnalytics(
                    parameters: parameters,
                    authToken: authToken,
                    isBackgroundSession: true
                )
            }

            return ([:], error)
        }
    }

    
    func sendPurchaseAnalytics(analytics: AttrubutionPurchaseRequestModel, userId: String,
                               authToken: String, isBackgroundSession: Bool = false) async -> Bool {
        guard let url = subscribeURL,
               let jsonData = try? JSONEncoder().encode(analytics) else {
             print("[AppServices] \n\n\nANALYTICS SEND ERROR\n\n\n")
             return false
         }

         let request = createRequest(url: url, body: jsonData, authToken: authToken)
         let taskSession = isBackgroundSession ? waitingSession : session

         do {
             let (data, _) = try await taskSession.data(for: request)
             return data != nil
         } catch {
             handleServerError()
             if !taskSession.configuration.waitsForConnectivity {
                 return await sendPurchaseAnalytics(
                     analytics: analytics,
                     userId: userId,
                     authToken: authToken,
                     isBackgroundSession: true
                 )
             }

             return false
         }
    }
    
    func sendAppTransaction(parameters: AttributionAppTransactionRequestModel, authToken: String) async -> Bool {
        guard let url = appTransactionURL,
              let jsonData = try? JSONEncoder().encode(parameters) else {
            print("[AppServices] \n\n\nANALYTICS SEND ERROR\n\n\n")
            return false
        }
        
        let request = createRequest(url: url, body: jsonData, authToken: authToken)
        
        do {
            let (_, response) = try await session.data(for: request)
            // `true` stores the flag that stops every later request, so a response without 2xx must give `false`.
            return (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
        } catch {
            handleServerError()
            return false
        }
    }
    
    func sendConsent(parameters: AttributionConsentRequestModel, authToken: String) async -> Bool {
        guard let url = consentURL,
              let jsonData = try? JSONEncoder().encode(parameters) else {
            print("[AppServices] \n\n\nCONSENT SEND ERROR\n\n\n")
            return false
        }
        
        let request = createRequest(url: url, body: jsonData, authToken: authToken)
        
        do {
            let (_, response) = try await waitingSession.data(for: request)
            // `true` lets the saved value be deleted, so a response without 2xx must keep it.
            return (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
        } catch {
            handleServerError()
            return false
        }
    }
    
    func sendFCMToken(parameters: FCMTokenRequestModel, authToken: String,
                      isBackgroundSession: Bool = false,
                      completion: @escaping ((Bool) -> Void)) {
        let jsonDataOrNil = try? JSONEncoder().encode(parameters)
        
        guard let url = tokensURL, let jsonData = jsonDataOrNil else {
            print("[AppServices] \n\n\nFCM TOKEN SEND ERROR\n\n\n")
            completion(false)
            return
        }
        
        let request = createRequest(url: url, body: jsonData, authToken: authToken)
        
        let taskSession: URLSession
        if isBackgroundSession {
            taskSession = waitingSession
        } else {
            taskSession = session
        }
        
        let task = taskSession.dataTask(with: request) { (data, response, error) in
            if let _ = error {
                self.handleServerError()
                
                if taskSession.configuration.waitsForConnectivity == false {
                    self.sendFCMToken(parameters: parameters, authToken: authToken,
                                     isBackgroundSession: true, completion: completion)
                }
                
                completion(false)
                return
            }
            
            guard let _ = data else {
                completion(false)
                return
            }
            
            completion(true)
        }
        task.resume()
    }
    
}
