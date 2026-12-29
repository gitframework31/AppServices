import Foundation

/// A step of the launch whose state `framework_attribution` and `framework_finished` carry. The raw value is the property name.
enum LaunchStep: String, CaseIterable {
    /// Spelled as other apps already send this property: a corrected name would split its data.
    case attConcentGiven
    case remoteConfigLoaded
    case appsflyerWeb2AppHandled
    case attributionServerHandled
    case remoteConfigUpdated
}

/// The steps of the current attempt of the launch. A Configuration restart begins a new attempt, so its events report what the
/// restart did; facts of the process carry over into it.
struct LaunchSteps {
    static let initialAttempt = 1
    private(set) var attempt = Self.initialAttempt
    private var values: [LaunchStep: String] = [:]
    private var processFacts: [LaunchStep: String] = [:]

    mutating func beginAttempt() {
        attempt += 1
        values = processFacts
    }

    mutating func end(_ step: LaunchStep, error: Error?, of attempt: Int) {
        guard attempt == self.attempt else { return }
        values[step] = Self.value(of: error)
    }

    mutating func endForProcess(_ step: LaunchStep, error: Error?) {
        processFacts[step] = Self.value(of: error)
        values[step] = processFacts[step]
    }

    var status: [String: String] {
        Dictionary(uniqueKeysWithValues: LaunchStep.allCases.map { ($0.rawValue, values[$0] ?? "not finished") })
    }

    private static func value(of error: Error?) -> String {
        error.map { "error: \(($0 as NSError).code)" } ?? "finished"
    }
}

/// The value of `appsflyerSession`. Starts of the launch and of returns from background can overlap and end in any order,
/// so a later start that fails does not hide one still in flight, and a session that started stays started.
struct AppsflyerSessionStatus {
    private var hasStarted = false
    private var startsInFlight = 0
    private var lastError: NSError?

    var value: String {
        if hasStarted {
            return "started"
        }
        if startsInFlight > 0 {
            return "starting"
        }
        if let lastError {
            return "error: \(lastError.domain) \(lastError.code)"
        }
        return "not started"
    }

    mutating func startBegan() {
        startsInFlight += 1
    }

    mutating func startEnded(error: Error?) {
        startsInFlight -= 1
        if let error {
            lastError = error as NSError
        } else {
            hasStarted = true
        }
    }
}
