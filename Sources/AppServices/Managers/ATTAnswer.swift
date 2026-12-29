import AppTrackingTransparency
import Foundation


struct ATTAnswer: Sendable {
    enum Source: Sendable {
        case determinedStatus // The system status was already determined when checked, and no request was in flight.
        case systemCallback
        case statusReread     // A re-read of the system status while the ATT request was in flight.
        case timeout
        case hostApp
    }

    let status: ATTrackingManager.AuthorizationStatus
    let source: Source

    var isNoAnswer: Bool {
        status == .notDetermined
    }

    /// The timeout error marks every No answer, also one the Host app passed.
    var error: Error? {
        isNoAnswer ? NSError(domain: "appservices.att.timeout", code: 6456) : nil
    }
}

/// Holds the single ATT answer of a Launch. The first accepted one stays until the process ends;
/// it may be accepted before the framework is started.
actor ATTAnswerBox {
    private(set) var accepted: ATTAnswer?
    private var waiters: [CheckedContinuation<ATTAnswer, Never>] = []


    func accept(_ status: ATTrackingManager.AuthorizationStatus, from source: ATTAnswer.Source) -> Bool {
        let proposed = ATTAnswer(status: status, source: source)

        guard accepted == nil else {
            return false
        }

        guard proposed.isNoAnswer == false || source == .timeout || source == .hostApp else {
            return false
        }

        accepted = proposed
        waiters.forEach { $0.resume(returning: proposed) }
        waiters.removeAll()

        return true
    }

    func wait() async -> ATTAnswer {
        await withCheckedContinuation { continuation in
            if let accepted {
                continuation.resume(returning: accepted)
            } else {
                waiters.append(continuation)
            }
        }
    }
}
