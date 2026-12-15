import SwiftUI

struct ForcesScreen: View {
    @Environment(AppState.self) private var state
    @State private var query = ""

    struct Data { let forces: [ForceSummary]; let local: String? }

    var body: some View {
        Loader(id: "forces" + state.dataKey, loadingText: "Fetching forces…", padded: true) {
            async let all = PoliceAPI.shared.forces()
            async let ref = try? PoliceAPI.shared.locate(state.coordinate)
            return Data(forces: try await all, local: (await ref ?? nil)?.force)
        } content: { d in
            let q = query.trimmingCharacters(in: .whitespaces).lowercased()
            let shown = d.forces.filter { q.isEmpty || $0.name.lowercased().contains(q) || $0.id.contains(q) }
            List {
                if q.isEmpty, let local = d.local, let f = d.forces.first(where: { $0.id == local }) {
                    Section("Local to \(state.place.name)") {
                        row(f, local: true)
                    }
                }
                Section {
                    ForEach(shown) { row($0, local: false) }
                } header: {
                    Text("\(d.forces.count) forces")
                }
            }
            .overlay { if shown.isEmpty { ContentUnavailableView.search(text: query) } }
        }
        .navigationTitle("Forces")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Filter forces")
    }

    private func row(_ f: ForceSummary, local: Bool) -> some View {
        NavigationLink(value: Route.force(f.id)) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(f.name)
                    Text(f.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                let gaps = state.missingStops(f.id)
                if !state.months.isEmpty, gaps > 0 {
                    Badge(text: "\(gaps) gaps", symbol: "exclamationmark.triangle.fill", tint: .orange)
                        .accessibilityLabel("Missing \(gaps) of the last 12 months of stop and search")
                }
                if local { Image(systemName: "location.fill").foregroundStyle(.tint) }
            }
        }
    }
}

struct ForceDetailScreen: View {
    let id: String
    @Environment(AppState.self) private var state
    @State private var hoodQuery = ""

    struct Data { let force: ForceDetail; let people: [Officer]; let hoods: [NeighbourhoodSummary] }

    var body: some View {
        Loader(id: "force/\(id)", loadingText: "Fetching the force…", padded: true) {
            async let f = PoliceAPI.shared.force(id)
            async let p = try? PoliceAPI.shared.forcePeople(id)
            async let n = try? PoliceAPI.shared.neighbourhoods(id)
            guard let force = try await f else { throw APIError.server(404) }
            return Data(force: force, people: await p ?? [], hoods: await n ?? [])
        } content: { d in
            content(d)
                .navigationTitle(d.force.name)
        }
        .navigationBarTitleDisplayMode(.large)
    }

    private func content(_ d: Data) -> some View {
        let f = d.force
        let gaps = state.missingStops(id)
        let q = hoodQuery.trimmingCharacters(in: .whitespaces).lowercased()
        let hoods = d.hoods
            .filter { q.isEmpty || Fmt.plain($0.name).lowercased().contains(q) }
            .sorted { Fmt.plain($0.name).localizedStandardCompare(Fmt.plain($1.name)) == .orderedAscending }
        return List {
            Section {
                LabeledContent("Force id") { Text(f.id).font(.body.monospaced()) }
                if let t = f.telephone?.nilIfEmpty, let u = URL(string: "tel:\(t.replacingOccurrences(of: " ", with: ""))") {
                    LabeledContent("Telephone") { Link(t, destination: u) }
                }
                if let s = f.url, let u = URL(string: s), u.scheme?.hasPrefix("http") == true {
                    LabeledContent("Website") {
                        Link(s.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/")), destination: u)
                            .lineLimit(1)
                    }
                }
                NavigationLink(value: Route.availability(focus: id)) {
                    HStack {
                        Text("Stop and search")
                        Spacer(minLength: 8)
                        if state.months.isEmpty { Text("–").foregroundStyle(.secondary) }
                        else if gaps > 0 {
                            Label("\(gaps) of 12 missing", systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                        } else {
                            Label("All 12 published", systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.green)
                        }
                    }
                }
            }

            let methods = (f.engagementMethods ?? []).compactMap { e -> (String, URL)? in
                guard let s = e.url, let u = URL(string: s), u.scheme?.hasPrefix("http") == true else { return nil }
                return (Fmt.titleCase(e.title?.nilIfEmpty ?? e.type ?? "Link"), u)
            }
            if !methods.isEmpty {
                Section("Get in touch") {
                    FlowLayout {
                        ForEach(methods, id: \.1) { title, url in
                            Link(destination: url) { Text(title).font(.subheadline) }
                                .buttonStyle(.glass)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            let about = Fmt.plain(f.description)
            if !about.isEmpty {
                Section("About this force") { Text(about).font(.subheadline) }
            }

            Section("Senior officers") {
                if d.people.isEmpty {
                    Text("This force does not publish a senior officer list.").foregroundStyle(.secondary)
                } else {
                    ForEach(Array(d.people.enumerated()), id: \.offset) { _, p in
                        OfficerRow(officer: p)
                    }
                }
            }

            Section {
                if d.hoods.isEmpty {
                    Text("No neighbourhoods published.").foregroundStyle(.secondary)
                } else {
                    TextField("Filter \(Fmt.num(d.hoods.count)) neighbourhoods", text: $hoodQuery)
                        .textFieldStyle(.plain)
                    ForEach(hoods) { n in
                        NavigationLink(Fmt.plain(n.name), value: Route.neighbourhood(force: id, id: n.id))
                    }
                    if hoods.isEmpty { Text("No matches.").foregroundStyle(.secondary) }
                }
            } header: {
                Text("Neighbourhoods")
            }
        }
    }
}

private struct OfficerRow: View {
    let officer: Officer
    @State private var open = false
    var body: some View {
        let bio = Fmt.plain(officer.bio)
        VStack(alignment: .leading, spacing: 4) {
            Text(officer.name).font(.subheadline.weight(.semibold))
            Text(officer.rank ?? "").font(.footnote).foregroundStyle(.secondary)
            if !bio.isEmpty {
                Text(bio).font(.footnote).lineLimit(open ? nil : 3)
                Button(open ? "Less" : "Biography") { withAnimation { open.toggle() } }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.borderless)
            }
        }
    }
}

// MARK: Availability

struct AvailabilityScreen: View {
    let focus: String?
    @Environment(AppState.self) private var state
    @State private var onlyGaps = false

    var body: some View {
        Loader(id: "availability\(state.months.count)", loadingText: "Fetching forces…", padded: true) {
            try await PoliceAPI.shared.forces()
        } content: { all in
            content(all)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Data availability")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Toggle(isOn: $onlyGaps.animation()) { Label("Only gaps", systemImage: "line.3.horizontal.decrease") }
                    .toggleStyle(.button)
            }
        }
    }

    private func content(_ all: [ForceSummary]) -> some View {
        let recent = Array(state.months.prefix(12).reversed())
        let rows = all.map { f in (f, recent.map { $0.stopAndSearch.contains(f.id) }) }
            .filter { !onlyGaps || $0.1.contains(false) }
            .sorted { a, b in
                if a.0.id == focus { return true }
                if b.0.id == focus { return false }
                return a.0.name < b.0.name
            }
        let totalGaps = all.reduce(0) { acc, f in acc + recent.filter { !$0.stopAndSearch.contains(f.id) }.count }
        let complete = all.filter { f in recent.allSatisfy { $0.stopAndSearch.contains(f.id) } }.count
        return Page {
            Text("Which forces published stop-and-search data each month. Street-level crime is published for every month listed.")
                .font(.subheadline).foregroundStyle(.secondary)
            StatGrid(stats: [
                Stat(value: "\(state.months.count)", label: "months of data, \(Fmt.month(state.months.last?.date, short: true)) to \(Fmt.month(state.months.first?.date, short: true))"),
                Stat(value: "\(all.count)", label: "forces"),
                Stat(value: "\(complete)", label: "published stop and search every month, last 12"),
                Stat(value: Fmt.num(totalGaps), label: "force-months missing in the last 12"),
            ])
            SectionCard("Stop and search, by force", subtitle: "Last 12 months · \(rows.count) forces shown") {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 3) {
                        Text("").frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(recent, id: \.date) { m in
                            Text(String(Fmt.monthAbbrev(m.date).prefix(1)))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 14)
                        }
                        Text("").frame(width: 34)
                    }
                    .padding(.bottom, 6)
                    .accessibilityHidden(true)
                    ForEach(rows, id: \.0.id) { f, cells in
                        NavigationLink(value: Route.force(f.id)) {
                            HStack(spacing: 3) {
                                Text(f.name)
                                    .font(.footnote.weight(f.id == focus ? .bold : .regular))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                ForEach(Array(cells.enumerated()), id: \.offset) { _, ok in
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(ok ? Color.green.opacity(0.75) : Color.orange.opacity(0.18))
                                        .overlay { if !ok { Image(systemName: "xmark").font(.system(size: 7, weight: .black)).foregroundStyle(.orange) } }
                                        .frame(width: 14, height: 18)
                                }
                                Text("\(cells.filter { $0 }.count)/\(cells.count)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 34, alignment: .trailing)
                            }
                            .padding(.vertical, 5)
                            .padding(.horizontal, f.id == focus ? 6 : 0)
                            .background(f.id == focus ? Color.accentColor.opacity(0.12) : .clear, in: .rect(cornerRadius: 8))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(f.name): published \(cells.filter { $0 }.count) of \(cells.count) months")
                    }
                    HStack(spacing: 14) {
                        Label("Published", systemImage: "square.fill").foregroundStyle(.green)
                        Label("Gap", systemImage: "xmark.square").foregroundStyle(.orange)
                    }
                    .font(.caption)
                    .padding(.top, 10)
                }
            }
        }
    }
}
