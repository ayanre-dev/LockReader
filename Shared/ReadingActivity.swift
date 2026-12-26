import ActivityKit
import AppIntents
import Foundation

struct ReadingActivity: ActivityAttributes, Sendable {
    enum Status: String, Codable, Hashable, Sendable {
        case reading, beginning, end, finished, ended, bookChanged, unavailable, imageUnavailable

        var message: String? {
            switch self {
            case .reading: nil
            case .beginning: "Start of book."
            case .end: "End of book."
            case .finished: "Session finished."
            case .ended: "Session ended."
            case .bookChanged: "Book changed. Start a new session."
            case .unavailable: "Could not read this page. Try again."
            case .imageUnavailable: "Illustration unavailable."
            }
        }

        var canTurn: Bool { self != .finished && self != .ended && self != .bookChanged }
    }

    struct ContentState: Codable, Hashable, Sendable {
        let title: String
        let lines: [String]
        let font: String
        var hasPrevious: Bool
        var hasNext: Bool
        var status: Status
        var appGroupChallenge: UUID?
        var hasImage: Bool?
        var imageID: UUID?
    }

    let sessionID: String
    let bookID: String
    let deadline: Date
}

struct ToggleReadingImageIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Toggle LockReader illustration"

    @Parameter(title: "Reading session") var sessionID: String

    init() {}

    init(sessionID: String) { self.sessionID = sessionID }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if LOCKREADER_APP
        await ReadingActivityCoordinator.toggleImage(sessionID: sessionID)
        #endif
        return .result()
    }
}

struct MoveReadingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Turn LockReader page"

    @Parameter(title: "Reading session") var sessionID: String
    @Parameter(title: "Turn forward") var forward: Bool

    init() {}

    init(sessionID: String, forward: Bool) {
        self.sessionID = sessionID
        self.forward = forward
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if LOCKREADER_APP
        await ReadingActivityCoordinator.move(sessionID: sessionID, forward: forward)
        #endif
        return .result()
    }
}

struct EndReadingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "End LockReader session"

    @Parameter(title: "Reading session") var sessionID: String

    init() {}

    init(sessionID: String) { self.sessionID = sessionID }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if LOCKREADER_APP
        _ = await ReadingActivityCoordinator.end(sessionID: sessionID)
        #endif
        return .result()
    }
}
