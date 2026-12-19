import Foundation

internal struct FCMTokenRequestModel: Codable {
    let userId: String
    let fcmToken: String
    let localization: String
    let environment: String?
}

