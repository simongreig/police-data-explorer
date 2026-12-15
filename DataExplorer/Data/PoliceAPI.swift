import Foundation
import CoreLocation

/// Errors shown to the user in plain words.
enum APIError: LocalizedError, Equatable {
    case tooMany
    case rateLimited
    case server(Int)
    case offline
    case badData

    var errorDescription: String? {
        switch self {
        case .tooMany: "There are more than 10,000 records here, which is more than can be shown. Try a smaller area or another month."
        case .rateLimited: "The police data service is busy. Wait a few seconds and try again."
        case .server(let code): "The police data service returned an error (\(code)). Try again shortly."
        case .offline: "Could not reach the police data service. Check the connection and try again."
        case .badData: "The police data service returned data in an unexpected format."
        }
    }
}

/// Client for data.police.uk and postcodes.io.
///
/// data.police.uk allows 15 requests a second with a burst of 30. Requests are spaced
/// at least 110 ms apart (about 9 a second), retried with back-off on 429 and 5xx,
/// and cached in memory for the session, with identical requests in flight shared.
actor PoliceAPI {
    static let shared = PoliceAPI()

    static let policeBase = URL(string: "https://data.police.uk/api/")!
    static let postcodesBase = URL(string: "https://api.postcodes.io/")!

    private let session: URLSession
    private let decoder: JSONDecoder
    private var cache: [URL: Data?] = [:]
    private var inFlight: [URL: Task<Data?, Error>] = [:]
    fileprivate var counts: [URL: Int] = [:]
    private var nextSlot = ContinuousClock.now
    private let gap = Duration.milliseconds(110)
    private let backoff: [Double] = [1.5, 4, 8, 15]

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.httpAdditionalHeaders = ["Accept": "application/json"]
        cfg.requestCachePolicy = .useProtocolCachePolicy
        session = URLSession(configuration: cfg)
        decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
    }

    // MARK: URLs

    static func policeURL(_ path: String, _ query: [String: String] = [:]) -> URL {
        var c = URLComponents(url: policeBase.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return c.url!
    }

    static func ll(_ v: Double) -> String { String(format: "%.6f", v) }

    static func crimesURL(_ c: CLLocationCoordinate2D, month: String, category: String = "all-crime") -> URL {
        policeURL("crimes-street/\(category)", ["lat": ll(c.latitude), "lng": ll(c.longitude), "date": month])
    }

    static func stopsURL(_ c: CLLocationCoordinate2D, month: String) -> URL {
        policeURL("stops-street", ["lat": ll(c.latitude), "lng": ll(c.longitude), "date": month])
    }

    // MARK: Endpoints

    func lastUpdated() async throws -> LastUpdated? { try await get(Self.policeURL("crime-last-updated")) }
    func availability() async throws -> [MonthAvailability] { try await get(Self.policeURL("crimes-street-dates")) ?? [] }
    func forces() async throws -> [ForceSummary] { try await get(Self.policeURL("forces")) ?? [] }
    func force(_ id: String) async throws -> ForceDetail? { try await get(Self.policeURL("forces/\(id)")) }
    func forcePeople(_ id: String) async throws -> [Officer] { try await get(Self.policeURL("forces/\(id)/people")) ?? [] }
    func neighbourhoods(_ force: String) async throws -> [NeighbourhoodSummary] { try await get(Self.policeURL("\(force)/neighbourhoods")) ?? [] }
    func neighbourhood(_ force: String, _ id: String) async throws -> Neighbourhood? { try await get(Self.policeURL("\(force)/\(id)")) }
    func boundary(_ force: String, _ id: String) async throws -> [LatLng] { try await get(Self.policeURL("\(force)/\(id)/boundary")) ?? [] }
    func team(_ force: String, _ id: String) async throws -> [Officer] { try await get(Self.policeURL("\(force)/\(id)/people")) ?? [] }
    func events(_ force: String, _ id: String) async throws -> [PoliceEvent] { try await get(Self.policeURL("\(force)/\(id)/events")) ?? [] }
    func priorities(_ force: String, _ id: String) async throws -> [Priority] { try await get(Self.policeURL("\(force)/\(id)/priorities")) ?? [] }
    func categories(month: String) async throws -> [CrimeCategory] { try await get(Self.policeURL("crime-categories", ["date": month])) ?? [] }
    func outcomes(for persistentId: String) async throws -> CrimeOutcomes? { try await get(Self.policeURL("outcomes-for-crime/\(persistentId)")) }

    func locate(_ c: CLLocationCoordinate2D) async throws -> NeighbourhoodRef? {
        try await get(Self.policeURL("locate-neighbourhood", ["q": "\(Self.ll(c.latitude)),\(Self.ll(c.longitude))"]))
    }

    func crimes(_ c: CLLocationCoordinate2D, month: String) async throws -> [Crime] {
        try await get(Self.crimesURL(c, month: month)) ?? []
    }

    func stops(_ c: CLLocationCoordinate2D, month: String) async throws -> [StopSearch] {
        try await get(Self.stopsURL(c, month: month)) ?? []
    }

    func postcode(_ pc: String) async throws -> PostcodeResult? {
        let env: PostcodesEnvelope<PostcodeResult>? = try await get(Self.postcodesBase.appending(path: "postcodes/\(pc)"))
        return env?.result
    }

    func outcode(_ oc: String) async throws -> OutcodeResult? {
        let env: PostcodesEnvelope<OutcodeResult>? = try await get(Self.postcodesBase.appending(path: "outcodes/\(oc)"))
        return env?.result
    }

    // MARK: Core

    /// Fetch and decode. A 404 means "nothing here" and returns nil.
    func get<T: Decodable & Sendable>(_ url: URL) async throws -> T? {
        guard let data = try await data(url) else { return nil }
        do { return try decoder.decode(T.self, from: data) }
        catch { throw APIError.badData }
    }

    private func data(_ url: URL) async throws -> Data? {
        if let hit = cache[url] { return hit }
        if let running = inFlight[url] { return try await running.value }
        let task = Task { try await self.fetch(url) }
        inFlight[url] = task
        defer { inFlight[url] = nil }
        let result = try await task.value
        cache[url] = .some(result)
        return result
    }

    private func waitForSlot() async throws {
        let now = ContinuousClock.now
        let slot = max(now, nextSlot)
        nextSlot = slot + gap
        if slot > now { try await Task.sleep(until: slot, clock: .continuous) }
    }

    private func fetch(_ url: URL) async throws -> Data? {
        var attempt = 0
        while true {
            try await waitForSlot()
            let response: (Data, URLResponse)
            do { response = try await session.data(from: url) }
            catch is CancellationError { throw CancellationError() }
            catch {
                if (error as? URLError)?.code == .cancelled { throw CancellationError() }
                if attempt < backoff.count { try await pause(backoff[attempt]); attempt += 1; continue }
                throw APIError.offline
            }
            let (body, resp) = response
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            switch status {
            case 200..<300: return body
            case 404: return nil
            case 503 where url.host() == "data.police.uk" && url.path().contains("crimes-street"): throw APIError.tooMany
            case 429, 500..<600:
                guard attempt < backoff.count else { throw status == 429 ? APIError.rateLimited : APIError.server(status) }
                let retryAfter = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
                // Honour Retry-After, but never stall a screen for more than 10 s on one wait.
                let wait = min(max(retryAfter ?? 0, backoff[attempt]), 10)
                try await pause(wait)
                attempt += 1
            default: throw APIError.server(status)
            }
        }
    }

    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }
}

extension PoliceAPI {
    /// Total crimes for a month, remembered so the six-month trend doesn't re-decode lists.
    func crimeCount(_ c: CLLocationCoordinate2D, month: String) async throws -> Int {
        let key = Self.crimesURL(c, month: month)
        if let n = counts[key] { return n }
        let n = try await crimes(c, month: month).count
        counts[key] = n
        return n
    }
}
