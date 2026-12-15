import Foundation
import CoreLocation

// Codable shapes for data.police.uk and postcodes.io.
// The police API sends coordinates as strings and is loose with types,
// so the helpers below accept either a string or a number and never throw on a mismatch.

/// A number that may arrive as a JSON number or a numeric string.
struct FlexDouble: Decodable, Hashable, Sendable {
    let value: Double?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let d = try? c.decode(Double.self) { value = d }
        else if let s = try? c.decode(String.self) { value = Double(s) }
        else { value = nil }
    }
}

/// A string that may arrive as a string, number, bool or null. Non-strings become nil.
struct FlexString: Decodable, Hashable, Sendable {
    let value: String?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        value = try? c.decode(String.self)
    }
}

/// An object of string values, dropping anything that isn't a usable string.
struct StringMap: Decodable, Hashable, Sendable {
    let pairs: [(key: String, value: String)]
    private struct Key: CodingKey {
        var stringValue: String; var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        pairs = c.allKeys.compactMap { k in
            guard let v = try? c.decode(String.self, forKey: k), !v.isEmpty, v != "undefined" else { return nil }
            return (k.stringValue, v)
        }.sorted { $0.key < $1.key }
    }
    static func == (a: StringMap, b: StringMap) -> Bool { a.pairs.map(\.key) == b.pairs.map(\.key) && a.pairs.map(\.value) == b.pairs.map(\.value) }
    func hash(into h: inout Hasher) { for p in pairs { h.combine(p.key); h.combine(p.value) } }
}

struct LatLng: Decodable, Hashable, Sendable {
    let latitude: FlexDouble?
    let longitude: FlexDouble?
    var coordinate: CLLocationCoordinate2D? {
        guard let la = latitude?.value, let lo = longitude?.value else { return nil }
        return CLLocationCoordinate2D(latitude: la, longitude: lo)
    }
}

struct Street: Decodable, Hashable, Sendable {
    let id: Int?
    let name: String?
}

struct PointLocation: Decodable, Hashable, Sendable {
    let latitude: FlexDouble?
    let longitude: FlexDouble?
    let street: Street?
    var coordinate: CLLocationCoordinate2D? {
        guard let la = latitude?.value, let lo = longitude?.value else { return nil }
        return CLLocationCoordinate2D(latitude: la, longitude: lo)
    }
    /// "On or near Waterloo Road" becomes "Waterloo Road".
    var streetName: String {
        let n = street?.name ?? ""
        return n.replacingOccurrences(of: "On or near ", with: "").nilIfEmpty ?? "Unknown location"
    }
}

// MARK: Crime

struct OutcomeStatus: Decodable, Hashable, Sendable {
    let category: String?
    let date: String?
}

struct Crime: Decodable, Identifiable, Hashable, Sendable {
    let id: Int
    let category: String
    let location: PointLocation?
    let outcomeStatus: OutcomeStatus?
    let persistentId: String?
    let month: String?

    var outcomeLabel: String { outcomeStatus?.category ?? "No outcome recorded" }
    var hasTracking: Bool { !(persistentId ?? "").isEmpty }
}

struct CrimeCategory: Decodable, Hashable, Sendable {
    let url: String
    let name: String
}

struct CrimeOutcomes: Decodable, Sendable {
    struct Outcome: Decodable, Hashable, Sendable {
        struct Category: Decodable, Hashable, Sendable { let code: String?; let name: String? }
        let category: Category?
        let date: String?
    }
    let outcomes: [Outcome]
}

// MARK: Stop and search

struct StopSearch: Decodable, Hashable, Sendable {
    let type: String?
    let datetime: String?
    let ageRange: String?
    let gender: String?
    let legislation: String?
    let objectOfSearch: String?
    let selfDefinedEthnicity: String?
    let officerDefinedEthnicity: String?
    let outcome: FlexString?
    let outcomeLinkedToObjectOfSearch: Bool?
    let location: PointLocation?

    var outcomeText: String? { outcome?.value?.nilIfEmpty }
}

// MARK: Neighbourhoods

struct NeighbourhoodRef: Decodable, Hashable, Sendable {
    let force: String
    let neighbourhood: String
}

struct NeighbourhoodSummary: Decodable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
}

struct Neighbourhood: Decodable, Hashable, Sendable {
    struct Link: Decodable, Hashable, Sendable { let url: String?; let title: String? }
    let id: String
    let name: String?
    let urlForce: String?
    let description: String?
    let population: FlexString?
    let centre: LatLng?
    let contactDetails: StringMap?
    let links: [Link]?
}

struct Officer: Decodable, Hashable, Sendable {
    let name: String
    let rank: String?
    let bio: String?
}

struct PoliceEvent: Decodable, Hashable, Sendable {
    let title: String?
    let type: String?
    let description: String?
    let address: String?
    let startDate: String?
    let endDate: String?
}

struct Priority: Decodable, Hashable, Sendable {
    let issue: String?
    let action: String?
    let issueDate: String?
    let actionDate: String?
    enum CodingKeys: String, CodingKey {
        case issue, action
        case issueDate = "issue-date"
        case actionDate = "action-date"
    }
}

// MARK: Forces

struct ForceSummary: Decodable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
}

struct ForceDetail: Decodable, Hashable, Sendable {
    struct Engagement: Decodable, Hashable, Sendable {
        let type: String?; let title: String?; let description: String?; let url: String?
    }
    let id: String
    let name: String
    let description: String?
    let url: String?
    let telephone: String?
    let engagementMethods: [Engagement]?
}

// MARK: Availability

struct MonthAvailability: Decodable, Hashable, Sendable {
    let date: String
    let stopAndSearch: [String]
    enum CodingKeys: String, CodingKey {
        case date
        case stopAndSearch = "stop-and-search"
    }
}

struct LastUpdated: Decodable, Sendable { let date: String }

// MARK: postcodes.io

struct PostcodesEnvelope<T: Decodable & Sendable>: Decodable, Sendable {
    let result: T?
}

struct PostcodeResult: Decodable, Sendable {
    let postcode: String?
    let latitude: Double?
    let longitude: Double?
    let adminDistrict: String?
}

struct OutcodeResult: Decodable, Sendable {
    let outcode: String?
    let latitude: Double?
    let longitude: Double?
    let adminDistrict: [String]?
}

// MARK: Small helpers

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
