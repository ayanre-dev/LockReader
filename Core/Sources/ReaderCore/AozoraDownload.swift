import Foundation

public actor AozoraDownload {
    public static let shared = AozoraDownload()
    private let settings: UserDefaults
    private let cooldownKey = "Aozora.retryAfter.v1"
    private var downloading = false
    private var earliestRequest = Date.distantPast

    init(defaultsSuite: String? = nil) {
        settings = defaultsSuite.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    struct Response: Sendable {
        let status: Int
        let url: URL?
        let mimeType: String?
        let retryAfter: String?
        let data: Data
    }

    public func fetch(_ work: AozoraWork) async throws -> ReaderBook {
        try await fetch(work, request: { try await Self.request($0, byteLimit: AozoraWork.byteLimit) })
    }

    func fetch(
        _ work: AozoraWork,
        request: (URL) async throws -> Response,
        sleep: (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        now: () -> Date = { Date() }
    ) async throws -> ReaderBook {
        guard let url = work.url else { throw AozoraError.invalid }
        guard !downloading else { throw AozoraError.unavailable }
        guard (settings.object(forKey: cooldownKey) as? Date ?? .distantPast) <= now() else {
            throw AozoraError.blocked
        }
        downloading = true
        defer { downloading = false }
        for attempt in 0...2 {
            let delay = earliestRequest.timeIntervalSince(now())
            if delay > 0 { try await sleep(delay) }
            try Task.checkCancellation()
            do {
                let reply = try await request(url)
                earliestRequest = now().addingTimeInterval(2)
                guard reply.url == url else { throw AozoraError.invalid }
                switch reply.status {
                case 200:
                    guard ["text/html", "application/xhtml+xml"].contains(reply.mimeType ?? "") else {
                        throw AozoraError.invalid
                    }
                    return try work.parse(reply.data)
                case 403, 429:
                    let until = Self.retryDate(reply.retryAfter, now: now())
                    settings.set(until, forKey: cooldownKey)
                    throw AozoraError.blocked
                case 500...599: break
                default: throw AozoraError.unavailable
                }
            } catch let error as URLError {
                earliestRequest = now().addingTimeInterval(2)
                switch error.code {
                case .notConnectedToInternet, .dataNotAllowed: throw AozoraError.offline
                case .cancelled: throw CancellationError()
                case .timedOut, .networkConnectionLost: break
                default: throw AozoraError.unavailable
                }
            }
            earliestRequest = now().addingTimeInterval(attempt == 0 ? 2 : 4)
        }
        throw AozoraError.unavailable
    }

    public func fetchArtwork(for plan: ReadingStore.AozoraArtworkPlan) async throws -> AozoraArtworkBatch {
        try await fetchArtwork(for: plan, loadText: { try await self.fetch($0) },
                               request: { try await Self.request($0, byteLimit: AozoraArtwork.byteLimit) })
    }

    func fetchArtwork(
        for plan: ReadingStore.AozoraArtworkPlan,
        loadText: (AozoraWork) async throws -> ReaderBook,
        request: (URL) async throws -> Response,
        wait: (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        now: () -> Date = { Date() }
    ) async throws -> AozoraArtworkBatch {
        let original = plan.artwork == nil ? try await loadText(plan.work) : nil
        guard var artwork = plan.artwork ?? original?.aozoraArtwork else { throw AozoraError.invalid }
        var images: [String: Data] = [:]
        for reference in artwork.pending {
            try Task.checkCancellation()
            guard let url = URL(string: "https://www.aozora.gr.jp/" + reference.path),
                  plan.work.illustrationPath(url.absoluteString) == reference.path else { continue }
            let reply: Response
            do { reply = try await spacedImageRequest(url, request: request, wait: wait, now: now) }
            catch is CancellationError { throw CancellationError() }
            catch AozoraError.invalid {
                artwork.resolved.insert(reference.path)
                continue
            } catch { break }
            guard reply.url == url else { continue }
            if reply.status == 403 || reply.status == 429 {
                settings.set(Self.retryDate(reply.retryAfter, now: now()), forKey: cooldownKey)
                break
            }
            if reply.status == 404 || reply.status == 410 {
                artwork.resolved.insert(reference.path)
                continue
            }
            guard reply.status == 200 else { break }
            artwork.resolved.insert(reference.path)
            if ["image/png", "image/jpeg", "image/gif", "image/webp"].contains(reply.mimeType ?? ""),
               (1...AozoraArtwork.byteLimit).contains(reply.data.count),
               let png = try? LockImageThumbnail.make(from: reply.data, maxWidth: 900, maxHeight: 900),
               png.count <= AozoraArtwork.byteLimit {
                images[reference.path] = png
            }
        }
        return AozoraArtworkBatch(artwork: artwork, images: images, original: original)
    }

    private func spacedImageRequest(
        _ url: URL, request: (URL) async throws -> Response, wait: (TimeInterval) async throws -> Void,
        now: () -> Date
    ) async throws -> Response {
        guard !downloading else { throw AozoraError.unavailable }
        guard (settings.object(forKey: cooldownKey) as? Date ?? .distantPast) <= now() else {
            throw AozoraError.blocked
        }
        downloading = true
        defer {
            downloading = false
            earliestRequest = now().addingTimeInterval(2)
        }
        let delay = earliestRequest.timeIntervalSince(now())
        if delay > 0 { try await wait(delay) }
        try Task.checkCancellation()
        return try await request(url)
    }

    static func retryDate(_ header: String?, now: Date) -> Date {
        let value = header?.trimmingCharacters(in: .whitespaces) ?? ""
        if let seconds = Int(value), seconds >= 0 {
            return now.addingTimeInterval(Double(max(2, seconds)))
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        if let date = formatter.date(from: value) { return max(date, now.addingTimeInterval(2)) }
        return now.addingTimeInterval(3600)
    }

    private static func request(_ url: URL, byteLimit: Int) async throws -> Response {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 10
        configuration.httpAdditionalHeaders = ["User-Agent": "LockReader/1.0 (personal Aozora reader)"]
        let session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse else { throw AozoraError.invalid }
        var data = Data()
        if http.statusCode == 200 {
            guard http.expectedContentLength <= Int64(byteLimit) else { throw AozoraError.invalid }
            for try await byte in bytes {
                guard data.count < byteLimit else { throw AozoraError.invalid }
                data.append(byte)
            }
        }
        return Response(status: http.statusCode, url: http.url, mimeType: http.mimeType,
                        retryAfter: http.value(forHTTPHeaderField: "Retry-After"), data: data)
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
