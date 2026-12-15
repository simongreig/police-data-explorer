import SwiftUI
import CoreLocation

enum AppTab: String, Hashable {
    case overview, crime, neighbourhood, stops, search
}

/// Shared state: where we are looking, which month, and the month list from the API.
@MainActor @Observable
final class AppState {
    var tab: AppTab = .overview
    var place: Place { didSet { save() } }
    /// The second place on the Compare screen.
    var comparePlace: Place? { didSet { saveCompare() } }
    /// A screen to push on the Overview stack, e.g. Compare when started from Search.
    var pendingRoute: Route?
    /// Selected month, "yyyy-MM". Nil until the month list loads.
    var month: String?
    private(set) var months: [MonthAvailability] = []
    private(set) var categoryNames: [String: String] = [:]
    private(set) var monthsError: String?

    @ObservationIgnored private let key = "place.v1"
    @ObservationIgnored private let compareKey = "compare.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode(Place.self, from: data) {
            place = saved
        } else {
            place = .york
        }
        if let data = UserDefaults.standard.data(forKey: compareKey) {
            comparePlace = try? JSONDecoder().decode(Place.self, from: data)
        }
        #if DEBUG
        // Launch with `-startTab crime` to open a tab directly (used for screenshot checks).
        if let raw = UserDefaults.standard.string(forKey: "startTab"), let t = AppTab(rawValue: raw) { tab = t }
        #endif
    }

    private func save() {
        if let data = try? JSONEncoder().encode(place) { UserDefaults.standard.set(data, forKey: key) }
    }

    private func saveCompare() {
        if let comparePlace, let data = try? JSONEncoder().encode(comparePlace) {
            UserDefaults.standard.set(data, forKey: compareKey)
        } else {
            UserDefaults.standard.removeObject(forKey: compareKey)
        }
    }

    var coordinate: CLLocationCoordinate2D { place.coordinate }

    /// Changes whenever anything that affects the data on screen changes.
    var dataKey: String { "\(PoliceAPI.ll(place.latitude)),\(PoliceAPI.ll(place.longitude)),\(month ?? "")" }

    func loadMonths() async {
        guard months.isEmpty else { return }
        do {
            let list = try await PoliceAPI.shared.availability()
            months = list
            if month == nil { month = list.first?.date }
            monthsError = nil
            if let m = list.first?.date {
                let cats = (try? await PoliceAPI.shared.categories(month: m)) ?? []
                categoryNames = Dictionary(cats.map { ($0.url, $0.name) }, uniquingKeysWith: { a, _ in a })
            }
        } catch {
            monthsError = error.localizedDescription
        }
    }

    func retryMonths() async {
        months = []
        await loadMonths()
    }

    func categoryName(_ slug: String) -> String { categoryNames[slug] ?? Fmt.titleCase(slug) }

    /// Months ending at the selected one, newest first.
    func monthsUpToSelected(_ count: Int) -> [String] {
        let all = months.map(\.date)
        let start = all.firstIndex(of: month ?? "") ?? 0
        return Array(all.dropFirst(start).prefix(count))
    }

    /// Whether a force published stop and search for a month. Nil if the month isn't listed.
    func stopsPublished(_ force: String, _ month: String) -> Bool? {
        months.first { $0.date == month }.map { $0.stopAndSearch.contains(force) }
    }

    /// How many of the last 12 months a force is missing stop-and-search data for.
    func missingStops(_ force: String) -> Int {
        months.prefix(12).filter { !$0.stopAndSearch.contains(force) }.count
    }

    func go(to place: Place) {
        self.place = place
        if tab == .search { tab = .overview }
    }

    /// True while the launch location lookup is running.
    private(set) var locating = false

    /// On launch, move to where the user is. If location is off, slow, or outside the UK
    /// (the API covers England, Wales and Northern Ireland), keep the saved place.
    func useCurrentLocationOnLaunch() async {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "noLocate") { return }
        #endif
        guard !locating else { return }
        locating = true; defer { locating = false }
        let start = place
        let found: CLLocationCoordinate2D? = await withTaskGroup(of: CLLocationCoordinate2D?.self) { group in
            group.addTask { try? await LocationFinder.current() }
            group.addTask { try? await Task.sleep(for: .seconds(10)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let c = found, (Self.ukBounds.lat.contains(c.latitude) && Self.ukBounds.lon.contains(c.longitude)) else { return }
        let name = await Geocoder.name(for: c)
        // Someone searched while we waited: don't override their choice.
        guard place == start else { return }
        place = Place(name: name, latitude: c.latitude, longitude: c.longitude)
    }

    private static let ukBounds = (lat: 49.8...60.9, lon: -8.7...1.8)

    struct OutsideUK: LocalizedError {
        var errorDescription: String? { "You appear to be outside the UK, where this data isn't published. Search for a UK place instead." }
    }

    /// The compass button: move the map pin to where the user is now.
    func useMyLocation() async throws {
        let c = try await LocationFinder.current()
        guard Self.ukBounds.lat.contains(c.latitude), Self.ukBounds.lon.contains(c.longitude) else { throw OutsideUK() }
        let name = await Geocoder.name(for: c)
        go(to: Place(name: name, latitude: c.latitude, longitude: c.longitude))
    }

    /// Open Compare with the current place against another one.
    func startCompare(with other: Place) {
        comparePlace = other
        tab = .overview
        pendingRoute = .compare
    }

    /// Swap the two Compare places. The main place drives every other tab.
    func swapCompare() {
        guard let other = comparePlace else { return }
        comparePlace = place
        place = other
    }
}
