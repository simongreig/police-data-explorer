import SwiftUI
import MapKit

struct StopsScreen: View {
    @Environment(AppState.self) private var state
    @Environment(\.zoomNamespace) private var ns
    @Namespace private var fallbackNS

    var body: some View {
        NeedsMonth { month in
            Page {
                GapBanner(month: month)
                Loader(id: state.dataKey, loadingText: "Fetching stop and searches…") {
                    try await PoliceAPI.shared.stops(state.coordinate, month: month)
                } content: { list in
                    content(list, month)
                }
            }
            .navigationTitle("Stop and search")
            .navigationSubtitle(state.place.name)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder private func content(_ l: [StopSearch], _ month: String) -> some View {
        let nfa = l.filter { ($0.outcomeText ?? "").range(of: "no further action", options: .caseInsensitive) != nil }.count
        let arrest = l.filter { ($0.outcomeText ?? "").lowercased().hasPrefix("arrest") }.count
        let linked = l.filter { $0.outcomeLinkedToObjectOfSearch == true }.count
        StatGrid(stats: [
            Stat(value: Fmt.num(l.count), label: "searches, \(Fmt.month(month))"),
            Stat(value: Fmt.pct(nfa, l.count), label: "ended in no further action"),
            Stat(value: Fmt.pct(arrest, l.count), label: "ended in arrest"),
            Stat(value: Fmt.pct(linked, l.count), label: "outcome linked to what was searched for"),
        ])
        chart("Object of search", "What officers were looking for", l) { $0.objectOfSearch }
        chart("Outcome", "What happened next", l) { s in
            s.outcomeText.map { t in
                let x = t.hasPrefix("A ") ? String(t.dropFirst(2)) : t
                return x.prefix(1).uppercased() + x.dropFirst()
            }
        }
        chart("Legal power used", "Legislation recorded", l) { $0.legislation }
        chart("Age range", "Of the person searched", l) { $0.ageRange }
        MapCard(title: "Where searches happened", subtitle: "Within about a mile. Some searches have no location.",
                model: MapModel(points: MapModel.group(l, location: \.location, line: { _ in nil }, summarise: { items in
                    items.prefix(6).map { s in
                        let when = s.datetime.flatMap { ISO8601DateFormatter().date(from: $0) }?.formatted(.dateTime.day().month(.abbreviated).hour().minute()) ?? ""
                        return "\(when): \(s.objectOfSearch ?? "not recorded"), \(s.outcomeText ?? "no outcome")"
                    }
                }, records: { items in items.enumerated().map { i, s in
                    let when = s.datetime.flatMap { ISO8601DateFormatter().date(from: $0) }?.formatted(.dateTime.day().month(.abbreviated).year().hour().minute())
                    let who = [s.gender, s.ageRange.map { "aged \($0)" }, s.selfDefinedEthnicity ?? s.officerDefinedEthnicity].compactMap { $0?.nilIfEmpty }.joined(separator: ", ")
                    return PointRecord(id: "\(i)-\(s.datetime ?? "")", title: s.type ?? "Stop and search",
                                       subtitle: "Looking for: \(s.objectOfSearch ?? "not recorded"). Outcome: \(s.outcomeText ?? "none")",
                                       details: [when, who.nilIfEmpty, s.legislation].compactMap { $0 })
                } }), centre: state.place, noun: "search", nounPlural: "searches"),
                ns: ns ?? fallbackNS)
    }

    private func chart(_ title: String, _ sub: String, _ l: [StopSearch], _ key: @escaping (StopSearch) -> String?) -> some View {
        SectionCard(title, subtitle: sub) {
            BarList(rows: barRows(countBy(l) { key($0)?.nilIfEmpty ?? "Not recorded" }, limit: 7), total: l.count, empty: "No searches recorded here this month.")
        }
    }
}

/// Warns when the local force didn't publish stop and search for the month.
private struct GapBanner: View {
    let month: String
    @Environment(AppState.self) private var state

    var body: some View {
        Loader(id: state.dataKey + "gap", loadingText: "Checking the local force…") {
            try await Self.check(state, month)
        } content: { result in
            if let r = result {
                VStack(alignment: .leading, spacing: 10) {
                    Notice(title: "\(r.forceName) has not published stop-and-search data for \(Fmt.month(month))",
                           message: "Any searches shown come from other forces working in the area, such as British Transport Police, so this is a partial picture. \(r.forceName) is missing \(r.missing) of the last 12 months.")
                    NavigationLink(value: Route.availability(focus: r.force)) {
                        Label("See data availability", systemImage: "square.grid.3x3.topleft.filled")
                    }
                    .buttonStyle(.glass)
                }
            }
        }
    }

    struct Gap { let force: String; let forceName: String; let missing: Int }

    @MainActor
    static func check(_ state: AppState, _ month: String) async throws -> Gap? {
        guard let ref = try? await PoliceAPI.shared.locate(state.coordinate) else { return nil }
        guard state.stopsPublished(ref.force, month) == false else { return nil }
        let f = try? await PoliceAPI.shared.force(ref.force)
        return Gap(force: ref.force, forceName: f?.name ?? Fmt.titleCase(ref.force), missing: state.missingStops(ref.force))
    }
}
