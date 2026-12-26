import ActivityKit
import Foundation
import ReaderCore

struct ReadingActivityRequest {
    private static let imagePresentationVersion = 1
    enum StartError: LocalizedError {
        case duration, payload

        var errorDescription: String? {
            switch self {
            case .duration: "Choose a session length."
            case .payload: "This page is too large for the Lock Screen."
            }
        }
    }

    let attributes: ReadingActivity

    @MainActor
    static func replace(
        minutes: Int, store: ReadingStore, now: () -> Date = { Date() },
        endCurrent: () async -> Void,
        request: (ReadingActivity, ReadingActivity.ContentState) throws -> Void
    ) async throws {
        guard (1...480).contains(minutes) else { throw StartError.duration }
        let page = try await store.lockPage()
        let state = content(page)
        let attributes = ReadingActivity(
            sessionID: UUID().uuidString, bookID: page.position.bookID,
            deadline: now().addingTimeInterval(TimeInterval(minutes * 60))
        )
        guard Self(attributes: attributes).fits(state) else { throw StartError.payload }
        await endCurrent()
        try request(attributes, state)
    }

    func turn(forward: Bool, store: ReadingStore) async throws -> ReadingActivity.ContentState {
        let page = try await store.moveOnLockScreen(
            forward ? .next : .previous, bookID: attributes.bookID, deadline: attributes.deadline
        )
        return Self.content(page)
    }

    @MainActor
    func toggleImage(
        _ current: ReadingActivity.ContentState, store: ReadingStore, cache: ReadingImageCache
    ) async throws -> ReadingActivity.ContentState {
        guard Date() < attributes.deadline else { throw LockReadingError.expired }
        var state = current
        if state.imagePresentationVersion != Self.imagePresentationVersion {
            state = Self.content(try await store.lockPage(bookID: attributes.bookID))
            state.appGroupChallenge = current.appGroupChallenge
        }
        if state.imageID != nil {
            _ = try await store.lockPage(bookID: attributes.bookID)
            state.imageID = nil
            return state
        }
        guard let illustration = try await store.lockImage(bookID: attributes.bookID, deadline: attributes.deadline) else {
            state.hasImage = false
            state.status = .noImage
            return state
        }
        guard Date() < attributes.deadline else { throw LockReadingError.expired }
        state = Self.content(illustration.page)
        state.hasImage = true
        state.appGroupChallenge = current.appGroupChallenge
        do {
            state.imageID = try cache.write(illustration.thumbnail)
        } catch {
            throw ReadingImageCache.Failure.unavailable
        }
        return state
    }

    static func content(_ page: LockReadingPage) -> ReadingActivity.ContentState {
        makeContent(title: page.title, lines: page.lines, font: page.font,
                    hasPrevious: page.hasPrevious, hasNext: page.hasNext, hasImage: page.hasImage)
    }

    static func makeContent(
        title: String, lines: [String], font: String, hasPrevious: Bool, hasNext: Bool, hasImage: Bool? = false
    ) -> ReadingActivity.ContentState {
        func boundedTitle(_ value: String) -> String {
            var output = ""
            var bytes = 0
            for glyph in value {
                let size = String(glyph).utf8.count
                guard bytes + size <= 100 else { break }
                output.append(glyph)
                bytes += size
            }
            return output.isEmpty ? "LockReader" : output
        }
        let rows = Array(lines.prefix(3))
        return ReadingActivity.ContentState(
            title: boundedTitle(title), lines: rows + Array(repeating: "", count: 3 - rows.count),
            font: ["Mincho", "Gothic", "Rounded"].contains(font) ? font : "Mincho",
            hasPrevious: hasPrevious, hasNext: hasNext, status: .reading, hasImage: hasImage,
            imagePresentationVersion: imagePresentationVersion
        )
    }

    func fits(_ state: ReadingActivity.ContentState) -> Bool {
        let encoder = JSONEncoder()
        guard let staticData = try? encoder.encode(attributes),
              let content = try? encoder.encode(state) else { return false }
        return staticData.count + content.count < 4096
    }
}

@MainActor
enum ReadingActivityCoordinator {
    static let positionChanged = Notification.Name("LockReader.lockPositionChanged")
    private static let queue = ActivityUpdateQueue()
    private static var requestedActivity: Activity<ReadingActivity>?
    private static var lastSent: [String: ReadingActivity.ContentState] = [:]

    static func start(minutes: Int, store: ReadingStore = .shared) async -> String {
        await queue.run {
            await dismissLegacy()
            let existing = await current()
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return "Live Activities are disabled." }
            do {
                try await ReadingActivityRequest.replace(
                    minutes: minutes, store: store,
                    endCurrent: {
                        if let existing {
                            await finish(existing, status: Date() >= existing.attributes.deadline ? .finished : .ended)
                        }
                    },
                    request: { attributes, state in
                        let activity = try Activity.request(
                            attributes: attributes, content: content(state, attributes: attributes), pushType: nil
                        )
                        requestedActivity = activity
                        lastSent[activity.id] = state
                    }
                )
                return "Reading session started."
            } catch let error as ReadingActivityRequest.StartError {
                return error.errorDescription ?? "Could not start reading."
            } catch let error as LockReadingError {
                if let existing { await show(error, in: existing) }
                return error.errorDescription ?? "Could not start reading."
            } catch {
                if let existing { await show(error, in: existing) }
                return "Could not start reading. Try reopening the book."
            }
        }
    }

    static func move(sessionID: String, forward: Bool, store: ReadingStore = .shared) async {
        await queue.run {
            await dismissLegacy()
            guard let activity = await current(), activity.attributes.sessionID == sessionID else { return }
            do {
                let request = ReadingActivityRequest(attributes: activity.attributes)
                let state = try await request.turn(forward: forward, store: store)
                NotificationCenter.default.post(name: positionChanged, object: nil)
                await update(activity, state: state)
            } catch LockReadingError.expired {
                await finish(activity, status: .finished)
            } catch {
                await show(error, in: activity)
            }
        }
    }

    static func refresh(store: ReadingStore = .shared) async {
        await queue.run {
            await dismissLegacy()
            guard let activity = await current() else { return }
            do {
                let page = try await store.lockPage(bookID: activity.attributes.bookID)
                await update(activity, state: ReadingActivityRequest.content(page))
            } catch {
                await show(error, in: activity)
            }
        }
    }

    static func checkAppGroup() async -> String {
        await queue.run {
            guard let activity = await current() else { return "Start a Live Activity first." }
            let challenge = UUID()
            let message: String
            do {
                try AppGroupProbe(surface: .app).write(challenge)
                message = "Check file written. Look for the result on the Lock Screen."
            } catch let failure as AppGroupProbe.Failure {
                message = failure.errorDescription ?? "App Group: check failed."
            } catch {
                message = "App Group: check failed."
            }
            var state = lastSent[activity.id] ?? activity.content.state
            state.appGroupChallenge = challenge
            await update(activity, state: state)
            return message
        }
    }

    static func toggleImage(sessionID: String, store: ReadingStore = .shared) async {
        await queue.run {
            guard let activity = await current(), activity.attributes.sessionID == sessionID else { return }
            let current = lastSent[activity.id] ?? activity.content.state
            do {
                let request = ReadingActivityRequest(attributes: activity.attributes)
                let cache = ReadingImageCache(probe: AppGroupProbe(surface: .app))
                let next = try await request.toggleImage(current, store: store, cache: cache)
                await update(activity, state: next)
            } catch LockReadingError.expired {
                await finish(activity, status: .finished)
            } catch LockReadingError.bookChanged {
                await show(LockReadingError.bookChanged, in: activity)
            } catch LockReadingError.noBook {
                await show(LockReadingError.noBook, in: activity)
            } catch {
                var fallback = current
                fallback.imageID = nil
                fallback.status = error is ReadingImageCache.Failure ? .imageShowFailed : .imageLoadFailed
                await update(activity, state: fallback)
            }
        }
    }

    static func end(sessionID: String? = nil) async -> String {
        await queue.run {
            await dismissLegacy()
            guard let activity = await current(),
                  sessionID == nil || sessionID == activity.attributes.sessionID else {
                return "No reading session is running."
            }
            await finish(activity, status: .ended)
            return "Reading session ended."
        }
    }

    static func retireLegacy() async {
        await queue.run {
            await dismissLegacy()
            _ = await current()
        }
    }

    private static func dismissLegacy() async {
        for activity in Activity<SpikeActivity>.activities where activity.activityState != .dismissed {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    private static func current() async -> Activity<ReadingActivity>? {
        var activities = Activity<ReadingActivity>.activities
        if let requestedActivity, !activities.contains(where: { $0.id == requestedActivity.id }) {
            activities.append(requestedActivity)
        }
        let ids = Set(activities.map(\.id))
        lastSent = lastSent.filter { ids.contains($0.key) }
        var selection: Activity<ReadingActivity>?
        for activity in activities {
            let state = activity.activityState
            if state == .ended || state == .dismissed {
                if state == .ended { await finish(activity, status: .ended) }
                if requestedActivity?.id == activity.id { requestedActivity = nil }
                lastSent[activity.id] = nil
                continue
            }
            if Date() >= activity.attributes.deadline {
                await finish(activity, status: .finished)
            } else if state == .active || state == .stale {
                if selection == nil { selection = activity }
                else { await finish(activity, status: .ended) }
            }
        }
        return selection
    }

    private static func show(_ error: Error, in activity: Activity<ReadingActivity>) async {
        var state = lastSent[activity.id] ?? activity.content.state
        switch error as? LockReadingError {
        case .beginning: state.status = .beginning; state.hasPrevious = false
        case .end: state.status = .end; state.hasNext = false
        case .bookChanged, .noBook: state.status = .bookChanged; state.imageID = nil
        default: state.status = .unavailable
        }
        await update(activity, state: state)
    }

    private static func content(
        _ state: ReadingActivity.ContentState, attributes: ReadingActivity
    ) -> ActivityContent<ReadingActivity.ContentState> {
        ActivityContent(state: state, staleDate: attributes.deadline)
    }

    private static func update(
        _ activity: Activity<ReadingActivity>, state: ReadingActivity.ContentState
    ) async {
        if Date() >= activity.attributes.deadline {
            await finish(activity, status: .finished, keeping: state)
            return
        }
        guard activity.activityState == .active || activity.activityState == .stale else { return }
        let request = ReadingActivityRequest(attributes: activity.attributes)
        var outgoing = state
        outgoing.appGroupChallenge = outgoing.appGroupChallenge
            ?? lastSent[activity.id]?.appGroupChallenge ?? activity.content.state.appGroupChallenge
        if !request.fits(outgoing) {
            outgoing = lastSent[activity.id] ?? activity.content.state
            outgoing.status = .unavailable
        }
        await activity.update(content(outgoing, attributes: activity.attributes))
        lastSent[activity.id] = outgoing
    }

    private static func finish(
        _ activity: Activity<ReadingActivity>, status: ReadingActivity.Status,
        keeping state: ReadingActivity.ContentState? = nil
    ) async {
        var final = state ?? lastSent[activity.id] ?? activity.content.state
        final.status = status
        await activity.end(content(final, attributes: activity.attributes), dismissalPolicy: .immediate)
        if requestedActivity?.id == activity.id { requestedActivity = nil }
        lastSent[activity.id] = nil
    }
}
