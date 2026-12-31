import Foundation

public enum PageNotification {
    /// The owner of the phone has an automation that runs the Shortcut when a notification's title contains this.
    /// It is matched as written: never translate, capitalise or reword it.
    public static let title = "hasoub import"
}

/// What "Send waiting messages" came to. The Shortcut action returns the English text, unchanged since 0.5 so
/// that a Shortcut may compare it; the screen shows its own translation.
public enum SendNote: Codable, Equatable, Sendable {
    case notPaired, nothingWaiting
    case soFar(stored: Int, waiting: Int)
    case failed(storedBefore: Int?, reason: String, waiting: Int)
    case sent(stored: Int, invalid: Int)

    public var english: String {
        switch self {
        case .notPaired: return "Not paired: open hasoub and pair first."
        case .nothingWaiting: return "Nothing waiting."
        case .soFar(let stored, let waiting):
            return "Sent \(stored) so far; \(waiting) still waiting for the next run."
        case .failed(let before, let reason, let waiting):
            let sentPart = before.map { "Sent \($0) before the error. " } ?? ""
            return "\(sentPart)\(reason) \(waiting) still waiting."
        case .sent(let stored, let invalid):
            let invalidPart = invalid > 0 ? ", \(invalid) refused as invalid" : ""
            return "Sent: hasoub stored \(stored)\(invalidPart)."
        }
    }
}
