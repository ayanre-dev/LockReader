import ActivityKit
import Foundation
import ReaderCore
import UIKit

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
        let state = await withAozora(content(page), bookID: page.position.bookID, store: store)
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
    func shuffle(
        store: ReadingStore,
        submit: (LockReadingPage) async -> Void,
        prefetch: (String) -> Void
    ) async throws {
        let page = try await store.shuffleAozora(
            expected: attributes.bookID, deadline: attributes.deadline, requireAozora: true
        )
        await submit(page)
        prefetch(page.position.bookID)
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
        var state = makeContent(title: page.title, lines: page.lines, font: page.font,
                                hasPrevious: page.hasPrevious, hasNext: page.hasNext, hasImage: page.hasImage)
        state.selectedBookID = page.position.bookID
        return state
    }

    static func withAozora(
        _ state: ReadingActivity.ContentState, bookID: String, store: ReadingStore
    ) async -> ReadingActivity.ContentState {
        var state = state
        if (try? await store.book(bookID).source) == .aozora {
            state.canShuffle = await store.canShuffleAozora(excluding: bookID)
            state.canSave = (try? await store.isSavedAozora(bookID)) == false
        } else {
            state.canShuffle = false
            state.canSave = false
        }
        return state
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
    static let artworkChanged = Notification.Name("LockReader.aozoraArtworkChanged")
    private static let queue = ActivityUpdateQueue()
    private static var requestedActivity: Activity<ReadingActivity>?
    private static var lockPrefetch: (token: UUID, activityID: String, background: UIBackgroundTaskIdentifier,
                                      task: Task<Void, Never>)?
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
                let request = ReadingActivityRequest(attributes: effectiveAttributes(activity))
                let state = try await request.turn(forward: forward, store: store)
                NotificationCenter.default.post(name: positionChanged, object: nil)
                await update(activity, state: await ReadingActivityRequest.withAozora(
                    state, bookID: request.attributes.bookID, store: store
                ))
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
                let bookID = effectiveAttributes(activity).bookID
                let page = try await store.lockPage(bookID: bookID)
                await update(activity, state: await ReadingActivityRequest.withAozora(
                    ReadingActivityRequest.content(page), bookID: bookID, store: store
                ))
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
                let request = ReadingActivityRequest(attributes: effectiveAttributes(activity))
                let cache = ReadingImageCache(probe: AppGroupProbe(surface: .app))
                let next = try await request.toggleImage(current, store: store, cache: cache)
                await update(activity, state: await ReadingActivityRequest.withAozora(
                    next, bookID: request.attributes.bookID, store: store
                ))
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

    private static func effectiveAttributes(_ activity: Activity<ReadingActivity>) -> ReadingActivity {
        let state = lastSent[activity.id] ?? activity.content.state
        return ReadingActivity(sessionID: activity.attributes.sessionID,
                               bookID: state.selectedBookID ?? activity.attributes.bookID,
                               deadline: activity.attributes.deadline)
    }

    static func aozoraAction(
        sessionID: String, bookID: String?, save: Bool, store: ReadingStore = .shared
    ) async {
        await queue.run {
            guard let activity = await current(), activity.attributes.sessionID == sessionID else { return }
            let attributes = effectiveAttributes(activity)
            guard bookID == nil || bookID == attributes.bookID else { return }
            var state = lastSent[activity.id] ?? activity.content.state
            do {
                if save {
                    let changed = try await store.saveAozora(bookID: attributes.bookID, deadline: attributes.deadline)
                    state.status = changed ? .saved : .alreadySaved
                    state.canSave = false
                } else {
                    try await ReadingActivityRequest(attributes: attributes).shuffle(store: store) { page in
                        let next = await ReadingActivityRequest.withAozora(
                            ReadingActivityRequest.content(page), bookID: page.position.bookID, store: store
                        )
                        await update(activity, state: next)
                        NotificationCenter.default.post(name: positionChanged, object: nil)
                    } prefetch: { selectedID in
                        startLockPrefetch(for: activity, bookID: selectedID, store: store)
                    }
                    return
                }
                await update(activity, state: state)
                NotificationCenter.default.post(name: positionChanged, object: nil)
            } catch AozoraError.shuffleRequiresAozora {
                state.canShuffle = false
                state.status = .shuffleRequiresAozora
                await update(activity, state: state)
            } catch AozoraError.noPick {
                state.canShuffle = false
                state.status = .shuffleUnavailable
                await update(activity, state: state)
            } catch AozoraError.notAozora {
                state.canSave = false
                state.status = .saveUnavailable
                await update(activity, state: state)
            } catch LockReadingError.expired {
                await finish(activity, status: .finished)
            } catch LockReadingError.bookChanged {
                await show(LockReadingError.bookChanged, in: activity)
            } catch {
                state.status = save ? .saveFailed : .unavailable
                await update(activity, state: state)
            }
        }
    }

    private static func startLockPrefetch(
        for activity: Activity<ReadingActivity>, bookID: String, store: ReadingStore
    ) {
        if let previous = lockPrefetch { stopLockPrefetch(previous.token) }
        guard Date() < activity.attributes.deadline else { return }
        let token = UUID()
        let background = UIApplication.shared.beginBackgroundTask(withName: "Aozora pick") {
            Task { @MainActor in stopLockPrefetch(token) }
        }
        let task = Task { @MainActor in
            defer { stopLockPrefetch(token) }
            if let plan = try? await store.aozoraPlan(expectedBookID: bookID),
               let book = try? await AozoraDownload.shared.fetch(plan.work), !Task.isCancelled {
                await queue.run {
                    guard let active = await lockPrefetchActivity(token, activityID: activity.id, bookID: bookID)
                    else { return }
                    do { try await store.stageAozora(book, for: plan, deadline: active.attributes.deadline) }
                    catch { return }
                    guard lockPrefetch?.token == token else { return }
                    let state = lastSent[active.id] ?? active.content.state
                    let next = await ReadingActivityRequest.withAozora(state, bookID: bookID, store: store)
                    if next != state { await update(active, state: next) }
                }
            }
            guard !Task.isCancelled, Date() < activity.attributes.deadline,
                  let plan = try? await store.aozoraArtworkPlan(bookID: bookID),
                  let batch = try? await AozoraDownload.shared.fetchArtwork(for: plan), !Task.isCancelled
            else { return }
            await queue.run {
                guard let active = await lockPrefetchActivity(token, activityID: activity.id, bookID: bookID)
                else { return }
                if (try? await store.installAozoraArtwork(batch, for: plan, deadline: active.attributes.deadline)) == true {
                    NotificationCenter.default.post(name: artworkChanged, object: bookID)
                }
            }
        }
        lockPrefetch = (token, activity.id, background, task)
    }

    private static func lockPrefetchActivity(
        _ token: UUID, activityID: String, bookID: String
    ) async -> Activity<ReadingActivity>? {
        guard lockPrefetch?.token == token, let active = await current(), active.id == activityID,
              lockPrefetch?.token == token, effectiveAttributes(active).bookID == bookID,
              Date() < active.attributes.deadline else { return nil }
        return active
    }

    private static func stopLockPrefetch(_ token: UUID) {
        guard let running = lockPrefetch, running.token == token else { return }
        lockPrefetch = nil
        running.task.cancel()
        if running.background != .invalid { UIApplication.shared.endBackgroundTask(running.background) }
    }

    static func shuffleAozora(expected: String?, store: ReadingStore) async throws -> String {
        let result: Result<String, Error> = await queue.run {
            do {
                let activity = await current()
                let page = try await store.shuffleAozora(expected: expected)
                if let activity, effectiveAttributes(activity).bookID == expected {
                    await update(activity, state: await ReadingActivityRequest.withAozora(
                        ReadingActivityRequest.content(page), bookID: page.position.bookID, store: store
                    ))
                }
                return .success(page.position.bookID)
            } catch {
                return .failure(error)
            }
        }
        return try result.get()
    }

    static func refreshAozoraAvailability(store: ReadingStore) async {
        await queue.run {
            guard let activity = await current() else { return }
            let state = lastSent[activity.id] ?? activity.content.state
            let next = await ReadingActivityRequest.withAozora(state, bookID: effectiveAttributes(activity).bookID, store: store)
            if next != state { await update(activity, state: next) }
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
        if let running = lockPrefetch, running.activityID == activity.id { stopLockPrefetch(running.token) }
        var final = state ?? lastSent[activity.id] ?? activity.content.state
        final.status = status
        await activity.end(content(final, attributes: activity.attributes), dismissalPolicy: .immediate)
        if requestedActivity?.id == activity.id { requestedActivity = nil }
        lastSent[activity.id] = nil
    }
}
