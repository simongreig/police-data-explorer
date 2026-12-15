import SwiftUI
import MapKit

/// The "Local" tab: finds the neighbourhood for the current place, then shows it.
struct NeighbourhoodHereScreen: View {
    @Environment(AppState.self) private var state

    var body: some View {
        Loader(id: state.dataKey, loadingText: "Finding the policing neighbourhood…", padded: true) {
            try await PoliceAPI.shared.locate(state.coordinate)
        } content: { ref in
            if let ref {
                NeighbourhoodScreen(force: ref.force, id: ref.neighbourhood)
            } else {
                Page {
                    Notice(title: "No neighbourhood found here",
                           message: "data.police.uk covers England, Wales and Northern Ireland. Try a different place.",
                           symbol: "info.circle.fill", tint: .blue)
                }
                .navigationTitle("Neighbourhood")
            }
        }
        .background(Color(.systemGroupedBackground))
    }
}

struct NeighbourhoodScreen: View {
    let force: String
    let id: String
    @Environment(\.zoomNamespace) private var ns
    @Namespace private var fallbackNS

    struct Header { let hood: Neighbourhood?; let forceName: String }

    var body: some View {
        Page {
            Loader(id: "\(force)/\(id)", loadingText: "Fetching the neighbourhood…") {
                async let n = PoliceAPI.shared.neighbourhood(force, id)
                async let f = try? PoliceAPI.shared.force(force)
                return Header(hood: try await n, forceName: (await f ?? nil)?.name ?? Fmt.titleCase(force))
            } content: { h in
                if let n = h.hood {
                    header(n, h.forceName)
                    boundary(n)
                    TeamCard(force: force, id: id)
                    EventsCard(force: force, id: id)
                    PrioritiesCard(force: force, id: id)
                } else {
                    Notice(title: "Neighbourhood not found", message: "There is no neighbourhood \"\(id)\" in \(h.forceName).")
                }
            }
        }
        .navigationTitle("Neighbourhood")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func header(_ n: Neighbourhood, _ forceName: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Fmt.plain(n.name).nilIfEmpty ?? id).font(.largeTitle.weight(.bold))
            NavigationLink(value: Route.force(force)) {
                HStack(spacing: 4) {
                    Text("\(forceName) · neighbourhood \(id)")
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
                .font(.subheadline)
            }
            let contacts = contactLinks(n)
            if !contacts.isEmpty {
                FlowLayout {
                    ForEach(contacts, id: \.0) { title, symbol, url in
                        Link(destination: url) { Label(title, systemImage: symbol).font(.subheadline) }
                            .buttonStyle(.glass)
                    }
                }
                .padding(.top, 4)
            }
            let desc = Fmt.plain(n.description)
            if !desc.isEmpty {
                Text(desc).font(.body).foregroundStyle(.secondary).padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func contactLinks(_ n: Neighbourhood) -> [(String, String, URL)] {
        var out: [(String, String, URL)] = []
        for (k, v) in n.contactDetails?.pairs ?? [] {
            let url: URL?
            let symbol: String
            switch k {
            case "email": url = URL(string: "mailto:\(v)"); symbol = "envelope"
            case "telephone", "mobile": url = URL(string: "tel:\(v.replacingOccurrences(of: " ", with: ""))"); symbol = "phone"
            case "twitter": url = URL(string: v); symbol = "bubble.left"
            case "facebook": url = URL(string: v); symbol = "person.2"
            default: url = URL(string: v); symbol = "link"
            }
            if let url, ["mailto", "tel", "https", "http"].contains(url.scheme ?? "") { out.append((Fmt.titleCase(k), symbol, url)) }
        }
        if let s = n.urlForce, let u = URL(string: s), u.scheme?.hasPrefix("http") == true { out.append(("Force web page", "safari", u)) }
        return out
    }

    @ViewBuilder private func boundary(_ n: Neighbourhood) -> some View {
        Loader(id: "\(force)/\(id)/boundary", loadingText: "Drawing the boundary…") {
            try await PoliceAPI.shared.boundary(force, id).compactMap(\.coordinate)
        } content: { pts in
            let c = n.centre?.coordinate
            MapCard(title: "Boundary",
                    subtitle: pts.isEmpty ? "No boundary published" : Fmt.plural(pts.count, "boundary point"),
                    model: MapModel(centre: Place(name: Fmt.plain(n.name).nilIfEmpty ?? id, latitude: c?.latitude ?? 51.5, longitude: c?.longitude ?? -0.12),
                                    showSearchCircle: false, boundary: pts),
                    ns: ns ?? fallbackNS,
                    interactive: false)
        }
    }
}

private struct TeamCard: View {
    let force: String
    let id: String
    @State private var showNames = false

    var body: some View {
        Loader(id: "\(force)/\(id)/people", loadingText: "Fetching the team…") {
            try await PoliceAPI.shared.team(force, id)
        } content: { team in
            SectionCard("Neighbourhood team", subtitle: Fmt.plural(team.count, "officer")) {
                BarList(rows: barRows(countBy(team) { $0.rank?.nilIfEmpty ?? "Unknown" }), empty: "No team published.")
                if !team.isEmpty {
                    DisclosureGroup("Names", isExpanded: $showNames) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(team.prefix(40).enumerated()), id: \.offset) { _, p in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.name).font(.subheadline.weight(.semibold))
                                    Text(p.rank ?? "").font(.footnote).foregroundStyle(.secondary)
                                    let bio = Fmt.plain(p.bio)
                                    if !bio.isEmpty { Text(bio).font(.footnote).lineLimit(4) }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }
        }
    }
}

private struct EventsCard: View {
    let force: String
    let id: String
    @State private var draft: CalendarDraft?

    var body: some View {
        Loader(id: "\(force)/\(id)/events", loadingText: "Fetching events…") {
            try await PoliceAPI.shared.events(force, id)
        } content: { ev in
            SectionCard("Upcoming events", subtitle: Fmt.plural(ev.count, "event")) {
                if ev.isEmpty {
                    Text("No upcoming events published.").foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(ev.prefix(8).enumerated()), id: \.offset) { _, e in
                            let d = CalendarDraft(e)
                            Button { draft = d } label: { eventRow(e, canAdd: d != nil) }
                                .buttonStyle(.plain)
                                .disabled(d == nil)
                                .accessibilityHint(d == nil ? "" : "Adds this event to your calendar")
                        }
                    }
                }
            }
        }
        .sheet(item: $draft) { AddToCalendarSheet(draft: $0).ignoresSafeArea() }
    }
}

extension EventsCard {
    fileprivate func eventRow(_ e: PoliceEvent, canAdd: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            DateBadge(date: Fmt.ukDate(e.startDate))
            VStack(alignment: .leading, spacing: 3) {
                Text(Fmt.plain(e.title).nilIfEmpty ?? "Event").font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                if let s = Fmt.ukDate(e.startDate) {
                    let end = Fmt.ukDate(e.endDate)
                    Text(s.formatted(.dateTime.weekday(.abbreviated).hour().minute()) + (end.map { " – " + $0.formatted(.dateTime.hour().minute()) } ?? ""))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                let addr = Fmt.plain(e.address)
                if !addr.isEmpty { Label(addr, systemImage: "mappin.and.ellipse").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading) }
                let d = Fmt.plain(e.description)
                if !d.isEmpty { Text(d).font(.footnote).lineLimit(3).multilineTextAlignment(.leading) }
                if canAdd {
                    Label("Add to Calendar", systemImage: "calendar.badge.plus")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tint)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }
}

private struct DateBadge: View {
    let date: Date?
    var body: some View {
        VStack(spacing: 0) {
            Text(date?.formatted(.dateTime.month(.abbreviated)).uppercased() ?? "–").font(.caption2.weight(.bold)).foregroundStyle(.red)
            Text(date?.formatted(.dateTime.day()) ?? "").font(.title3.weight(.bold)).monospacedDigit()
        }
        .frame(width: 50, height: 50)
        .glassEffect(.regular, in: .rect(cornerRadius: 14, style: .continuous))
    }
}

private struct PrioritiesCard: View {
    let force: String
    let id: String

    var body: some View {
        Loader(id: "\(force)/\(id)/priorities", loadingText: "Fetching priorities…") {
            try await PoliceAPI.shared.priorities(force, id)
        } content: { pr in
            SectionCard("Local policing priorities", subtitle: Fmt.plural(pr.count, "priority", "priorities")) {
                if pr.isEmpty {
                    Text("No priorities published.").foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(pr.enumerated()), id: \.offset) { i, p in
                            PriorityRow(priority: p)
                            if i < pr.count - 1 { Divider() }
                        }
                    }
                }
            }
        }
    }
}

private struct PriorityRow: View {
    let priority: Priority
    @State private var open = false

    var body: some View {
        let issue = Fmt.plain(priority.issue)
        let action = Fmt.plain(priority.action)
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 8) {
                if issue.count > 160 { Text(issue).font(.footnote) }
                if !action.isEmpty {
                    Text("\(Text("Action:").bold()) \(action)").font(.footnote)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(issue.count > 160 ? String(issue.prefix(160)) + "…" : issue).font(.subheadline).multilineTextAlignment(.leading)
                if let d = Fmt.ukDate(priority.issueDate) {
                    Text("Set \(d.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .tint(.primary)
    }
}
