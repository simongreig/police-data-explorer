import SwiftUI
import MapKit

struct OverviewScreen: View {
    @Environment(AppState.self) private var state

    var body: some View {
        NeedsMonth { month in
            Page {
                Hero()
                Loader(id: state.dataKey, loadingText: "Fetching live figures…") {
                    try await Self.load(state.coordinate, month)
                } content: { s in
                    StatGrid(stats: [
                        Stat(value: Fmt.num(s.crimes), label: "crimes within a mile, \(Fmt.month(month))", symbol: "chart.bar.fill", tab: .crime),
                        Stat(value: s.stops.map(Fmt.num) ?? "–", label: "stop and searches in the same area", symbol: "person.badge.shield.checkmark.fill", tab: .stops),
                        Stat(value: s.hoodName ?? "–", label: s.teamSize.map { "neighbourhood · \(Fmt.plural($0, "officer")) in the team" } ?? "policing neighbourhood", symbol: "building.columns.fill", tab: .neighbourhood),
                        Stat(value: s.updated.map { Fmt.month($0, short: true) } ?? "–", label: "latest month published", symbol: "calendar"),
                    ])
                }

                ExploreTiles()

                SectionCard("About this data") {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Crime and stop-and-search figures are published monthly by each force, usually around two months after the month ends.", systemImage: "calendar.badge.clock")
                        Label("Locations are anonymised to the nearest of a set of map points, so one point can stand for several nearby streets.", systemImage: "eye.slash")
                        Label("Not every force publishes every dataset every month. Data availability shows the gaps.", systemImage: "square.grid.3x3.topleft.filled")
                        Label {
                            Text("All figures come from [data.police.uk](https://data.police.uk), published by the Home Office under the Open Government Licence. This app is not affiliated with data.police.uk, the Home Office or any police force. Please raise any data discrepancies with the local police force.")
                        } icon: {
                            Image(systemName: "info.circle")
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Police Data Explorer")
            .navigationSubtitle("Live from data.police.uk")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: Route.compare) {
                        Label("Compare places", systemImage: "square.split.2x1")
                    }
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: Route.forces) {
                        Label("Forces", systemImage: "shield.lefthalf.filled")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: Route.availability(focus: nil)) {
                        Label("Data availability", systemImage: "square.grid.3x3.topleft.filled")
                    }
                }
            }
        }
    }

    struct Summary {
        var crimes: Int
        var stops: Int?
        var hoodName: String?
        var teamSize: Int?
        var updated: String?
    }

    static func load(_ c: CLLocationCoordinate2D, _ month: String) async throws -> Summary {
        let api = PoliceAPI.shared
        async let crimes = api.crimes(c, month: month)
        async let stops = try? api.stops(c, month: month)
        async let ref = try? api.locate(c)
        async let updated = try? api.lastUpdated()
        var s = Summary(crimes: try await crimes.count, stops: await stops?.count, updated: await updated?.date)
        if let r = await ref {
            async let n = try? api.neighbourhood(r.force, r.neighbourhood)
            async let t = try? api.team(r.force, r.neighbourhood)
            s.hoodName = Fmt.plain(await n?.name).nilIfEmpty ?? r.neighbourhood
            s.teamSize = await t?.count
        }
        return s
    }
}

/// A live Apple Maps hero for the current place, with the title floating on glass.
private struct Hero: View {
    @Environment(AppState.self) private var state
    @State private var position: MapCameraPosition = .automatic
    @State private var locating = false
    @State private var problem: String?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Map(position: $position, interactionModes: []) {
                MapCircle(center: state.coordinate, radius: 1609)
                    .foregroundStyle(Color.accentColor.opacity(0.12))
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                Marker(state.place.name, systemImage: "mappin", coordinate: state.coordinate).tint(.red)
            }
            .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
            .allowsHitTesting(false)

            Button {
                Task {
                    locating = true; defer { locating = false }
                    do { try await state.useMyLocation() }
                    catch { withAnimation { problem = error.localizedDescription } }
                }
            } label: {
                Group {
                    if locating { ProgressView() } else { Image(systemName: "location.fill").font(.title3) }
                }
                .frame(width: 48, height: 48)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .disabled(locating)
            .accessibilityLabel("Use my current location")
            .accessibilityIdentifier("useMyLocation")
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)

            if let problem {
                Text(problem)
                    .font(.footnote)
                    .padding(12)
                    .glassEffect(.regular, in: .rect(cornerRadius: 16, style: .continuous))
                    .padding(.leading, 10).padding(.top, 10)
                    .padding(.trailing, 70)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .task { try? await Task.sleep(for: .seconds(5)); withAnimation { self.problem = nil } }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("UK Police Data").font(.title2.weight(.bold))
                Text("Live figures for \(state.place.name). Search any place, postcode or coordinates.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 22, style: .continuous))
            .padding(10)
            .accessibilityElement(children: .combine)
        }
        .frame(height: 260)
        .clipShape(.rect(cornerRadius: 28, style: .continuous))
        .onAppear { position = .region(MKCoordinateRegion(center: state.coordinate, latitudinalMeters: 5200, longitudinalMeters: 5200)) }
        .onChange(of: state.place) {
            withAnimation(.smooth(duration: 0.8)) {
                position = .region(MKCoordinateRegion(center: state.coordinate, latitudinalMeters: 5200, longitudinalMeters: 5200))
            }
        }
    }
}

private struct ExploreTiles: View {
    @Environment(AppState.self) private var state

    struct Tile: Identifiable {
        let id: String
        let title: String
        let detail: String
        let symbol: String
        let action: Action
        enum Action { case tab(AppTab), route(Route) }
    }

    struct Group: Identifiable {
        let title: String
        let tiles: [Tile]
        var id: String { title }
    }

    let groups: [Group] = [
        Group(title: "Explore", tiles: [
            Tile(id: "crime", title: "Crime", detail: "Street-level crime and outcomes around any point", symbol: "chart.bar.xaxis", action: .tab(.crime)),
            Tile(id: "local", title: "Neighbourhoods", detail: "Boundaries, teams, events and local priorities", symbol: "building.columns", action: .tab(.neighbourhood)),
            Tile(id: "stops", title: "Stop and search", detail: "Searches, what was looked for and what happened", symbol: "person.badge.shield.checkmark", action: .tab(.stops)),
        ]),
        Group(title: "Compare", tiles: [
            Tile(id: "compare", title: "Compare places", detail: "Put two places side by side on the same charts", symbol: "square.split.2x1", action: .route(.compare)),
        ]),
        Group(title: "Overall", tiles: [
            Tile(id: "forces", title: "Forces", detail: "Every force, its contacts and senior officers", symbol: "shield.lefthalf.filled", action: .route(.forces)),
            Tile(id: "avail", title: "Data availability", detail: "Which months and forces have data", symbol: "square.grid.3x3.topleft.filled", action: .route(.availability(focus: nil))),
        ]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(groups) { g in
                VStack(alignment: .leading, spacing: 12) {
                    Text(g.title).font(.title3.weight(.bold))
                    ForEach(g.tiles) { t in
                        switch t.action {
                        case .tab(let tab):
                            Button { state.tab = tab } label: { row(t) }.buttonStyle(.plain)
                        case .route(let r):
                            NavigationLink(value: r) { row(t) }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.top, 8)
    }

    private func row(_ t: Tile) -> some View {
        HStack(spacing: 14) {
            Image(systemName: t.symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.tint)
                .frame(width: 48, height: 48)
                .glassEffect(.regular.tint(Color.accentColor.opacity(0.15)), in: .circle)
            VStack(alignment: .leading, spacing: 3) {
                Text(t.title).font(.headline)
                Text(t.detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .card(padding: 14)
        .contentShape(.rect)
    }
}
