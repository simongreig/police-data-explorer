import Foundation
import MapKit
import CoreLocation

/// A place the app can show data for.
struct Place: Hashable, Sendable, Codable {
    var name: String
    var latitude: Double
    var longitude: Double

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

    static let york = Place(name: "20 York Rd, London SE1 7ND", latitude: 51.503492, longitude: -0.11564)

    /// A few well-known places for demos, spread across the forces the API covers.
    static let samples: [Place] = [
        .york,
        Place(name: "Manchester Piccadilly", latitude: 53.4774, longitude: -2.2309),
        Place(name: "Birmingham New Street", latitude: 52.4778, longitude: -1.8990),
        Place(name: "Cardiff city centre", latitude: 51.4816, longitude: -3.1791),
        Place(name: "Leeds city centre", latitude: 53.7965, longitude: -1.5478),
        Place(name: "Belfast city centre", latitude: 54.5973, longitude: -5.9301),
    ]
}

/// Turns typed text into places: coordinates, UK postcodes and outcodes (postcodes.io),
/// and everything else through Apple Maps (MKLocalSearch).
enum Geocoder {
    /// The UK, used to keep Apple Maps suggestions to places the police API covers.
    static let ukRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 54.3, longitude: -3.2),
        span: MKCoordinateSpan(latitudeDelta: 11, longitudeDelta: 12))

    /// Results that can be worked out without Apple Maps: coordinates, postcodes and outcodes.
    static func quickResults(for input: String) async -> [Place] {
        let q = String(input.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        guard !q.isEmpty else { return [] }
        let postcode = /^[A-Z]{1,2}\d[A-Z\d]?\d[A-Z]{2}$/
        let outcode = /^[A-Z]{1,2}\d[A-Z\d]?$/
        let coords = /^\s*(-?\d{1,2}(?:\.\d+)?)\s*,\s*(-?\d{1,3}(?:\.\d+)?)\s*$/
        if let m = q.wholeMatch(of: coords), let lat = Double(m.1), let lng = Double(m.2), abs(lat) <= 90, abs(lng) <= 180 {
            return [Place(name: String(format: "%.4f, %.4f", lat, lng), latitude: lat, longitude: lng)]
        }
        let compact = q.uppercased().replacingOccurrences(of: " ", with: "")
        if compact.wholeMatch(of: postcode) != nil,
           let r = try? await PoliceAPI.shared.postcode(compact), let la = r.latitude, let lo = r.longitude {
            let name = [r.postcode, r.adminDistrict].compactMap { $0 }.joined(separator: ", ")
            return [Place(name: name, latitude: la, longitude: lo)]
        }
        if compact.wholeMatch(of: outcode) != nil,
           let r = try? await PoliceAPI.shared.outcode(compact), let la = r.latitude, let lo = r.longitude {
            let name = [r.outcode, r.adminDistrict?.first].compactMap { $0 }.joined(separator: ", ")
            return [Place(name: name, latitude: la, longitude: lo)]
        }
        return []
    }

    /// Resolve an Apple Maps suggestion to a place.
    @MainActor
    static func resolve(_ completion: MKLocalSearchCompletion) async throws -> Place? {
        let request = MKLocalSearch.Request(completion: completion)
        request.region = ukRegion
        let response = try await MKLocalSearch(request: request).start()
        guard let item = response.mapItems.first else { return nil }
        let c = item.location.coordinate
        let title = completion.title
        let sub = completion.subtitle
        let name = sub.isEmpty ? title : "\(title), \(sub.components(separatedBy: ",").first ?? sub)"
        return Place(name: name, latitude: c.latitude, longitude: c.longitude)
    }

    /// Name a coordinate using Apple Maps reverse geocoding.
    @MainActor
    static func name(for coordinate: CLLocationCoordinate2D) async -> String {
        let fallback = String(format: "%.4f, %.4f", coordinate.latitude, coordinate.longitude)
        guard let request = MKReverseGeocodingRequest(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)),
              let item = try? await request.mapItems.first else { return fallback }
        if let short = item.address?.shortAddress, !short.isEmpty { return short }
        if let full = item.addressRepresentations?.fullAddress(includingRegion: false, singleLine: true) { return full }
        return item.name ?? fallback
    }
}

/// Live Apple Maps suggestions as the user types.
@MainActor @Observable
final class PlaceCompleter: NSObject {
    var results: [MKLocalSearchCompletion] = []
    var isSearching = false
    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.region = Geocoder.ukRegion
        completer.regionPriority = .required
        completer.resultTypes = [.address, .pointOfInterest, .query]
    }

    func update(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.count < 2 { results = []; completer.cancel(); isSearching = false; return }
        isSearching = true
        completer.queryFragment = q
    }
}

extension PlaceCompleter: @preconcurrency MKLocalSearchCompleterDelegate {
    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        results = Array(completer.results.prefix(8))
        isSearching = false
    }
    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        isSearching = false
    }
}

/// One-shot "where am I" using the modern Core Location async API.
enum LocationFinder {
    enum Failure: LocalizedError {
        case denied, unavailable
        var errorDescription: String? {
            switch self {
            case .denied: "Location access is off. Turn it on in Settings, or search for a place instead."
            case .unavailable: "Your location isn't available right now."
            }
        }
    }

    @MainActor
    static func current() async throws -> CLLocationCoordinate2D {
        let session = CLServiceSession(authorization: .whenInUse)
        defer { session.invalidate() }
        for try await update in CLLocationUpdate.liveUpdates() {
            if let loc = update.location { return loc.coordinate }
            if update.authorizationDenied || update.authorizationDeniedGlobally || update.authorizationRestricted { throw Failure.denied }
        }
        throw Failure.unavailable
    }
}
