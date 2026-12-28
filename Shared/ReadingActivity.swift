import ActivityKit
import AppIntents
import Foundation
#if LOCKREADER_APP
import ReaderCore
#endif

struct ReadingActivity: ActivityAttributes, Sendable {
    enum Status: String, Codable, Hashable, Sendable {
        case reading, beginning, end, finished, ended, bookChanged, unavailable, imageUnavailable
        case noImage, imageLoadFailed, imageShowFailed
        case saved, alreadySaved, saveUnavailable, saveFailed, shuffleUnavailable, shuffleRequiresAozora

        var message: String? {
            switch self {
            case .reading: nil
            case .saved: "Saved to Library."
            case .alreadySaved: "Already saved."
            case .saveUnavailable: "Save applies to Aozora picks."
            case .saveFailed: "Could not save this work."
            case .shuffleRequiresAozora: "Shuffle is available in Aozora books."
            case .shuffleUnavailable: "No offline shuffle pick is ready."
            case .beginning: "Start of book."
            case .end: "End of book."
            case .finished: "Session finished."
            case .ended: "Session ended."
            case .bookChanged: "Book changed. Start a new session."
            case .unavailable: "Could not read this page. Try again."
            case .imageUnavailable: "Illustration unavailable."
            case .noImage: "No image in this book"
            case .imageLoadFailed: "Could not load the illustration."
            case .imageShowFailed: "Could not show the illustration."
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
        var theme: ReaderTheme?
        var hasImage: Bool?
        var imageID: UUID?
        var imagePresentationVersion: Int?
        var selectedBookID: String?
        var canSave: Bool?
        var canShuffle: Bool?
    }

    let sessionID: String
    let bookID: String
    let deadline: Date
}

struct ToggleReadingImageIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Toggle LockReader illustration"
    static let openAppWhenRun = false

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

struct AozoraReadingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Save or shuffle LockReader work"
    static let openAppWhenRun = false

    @Parameter(title: "Reading session") var sessionID: String
    @Parameter(title: "Displayed book") var bookID: String?
    @Parameter(title: "Save current work") var save: Bool

    init() {}

    init(sessionID: String, bookID: String, save: Bool) {
        self.sessionID = sessionID
        self.bookID = bookID
        self.save = save
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if LOCKREADER_APP
        await ReadingActivityCoordinator.aozoraAction(sessionID: sessionID, bookID: bookID, save: save)
        #endif
        return .result()
    }
}
