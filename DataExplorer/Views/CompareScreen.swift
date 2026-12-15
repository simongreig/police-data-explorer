import SwiftUI
import Charts
import MapKit

/// Two places side by side on the same charts. The first place is the app's main place,
/// so swapping or changing it carries through to the other tabs.
struct CompareScreen: View {
    @Environment(AppState.self) private var state
    @State private var picking: ComparePicker.Target?

    var body: some View {
        NeedsMonth { month in
            Page {
                PlacesCard(picking: $picking)
                if let other = state.comparePlace {
                    let names = CompareNames(a: state.place.name, b: other.name)
                    let a = state.place
                    Loader(id: "\(Self.key(a, month))|\(Self.key(other, month))", loadingText: "Fetching both places…") {
                        async let x = Self.side(a, month)
                        async let y = Self.side(other, month)
                        return try await (x, y)
                    } content: { pair in
                        CompareResults(a: pair.0, b: pair.1, names: names, month: month)
                    }
                    CompareTrend(a: a, b: other, names: names)
                } else {
                    SectionCard("Choose a second place", subtitle: "See crime and stop and search for two places on the same charts.") {
                        Button {
                            picking = .second
                        } label: {
                            Label("Choose a place", systemImage: "plus").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                    }
                }
            }
            .navigationTitle("Compare")
            .navigationSubtitle("Within a mile · \(Fmt.month(month))")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $picking) { ComparePicker(target: $0) }
        }
    }

    static func key(_ p: Place, _ month: String) -> String {
        "\(PoliceAPI.ll(p.latitude)),\(PoliceAPI.ll(p.longitude)),\(month)"
    }

    struct Side: Sendable {
        var crimes: [Crime]
        var stops: [StopSearch]?
        var hood: String?
    }

    static func side(_ p: Place, _ month: String) async throws -> Side {
        let api = PoliceAPI.shared
        async let crimes = api.crimes(p.coordinate, month: month)
        async let stops = try? api.stops(p.coordinate, month: month)
        async let ref = try? api.locate(p.coordinate)
        var s = Side(crimes: try await crimes, stops: await stops)
        if let r = await ref {
            let n = try? await api.neighbourhood(r.force, r.neighbourhood)
            s.hood = Fmt.plain(n?.name).nilIfEmpty ?? r.neighbourhood
        }
        return s
    }
}

/// Series names for the two places, kept distinct even if both have the same name.
struct CompareNames: Hashable {
    let a: String
    let b: String
    init(a: String, b: String) {
        self.a = a
        self.b = a == b ? b + " (2)" : b
    }
}

// MARK: Places

private struct PlacesCard: View {
    @Environment(AppState.self) private var state
    @Binding var picking: ComparePicker.Target?

    var body: some View {
        VStack(spacing: 0) {
            row(state.place.name, color: Palette.first, symbol: "circle.fill", target: .first)
            HStack {
                Rectangle().fill(.separator).frame(height: 0.5)
                Button {
                    withAnimation(.snappy) { state.swapCompare() }
                } label: {
                    Image(systemName: "arrow.up.arrow.down").font(.footnote.weight(.bold)).frame(width: 32, height: 32)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .disabled(state.comparePlace == nil)
                .accessibilityLabel("Swap places")
                Rectangle().fill(.separator).frame(height: 0.5)
            }
            .padding(.vertical, 6)
            if let other = state.comparePlace {
                row(other.name, color: Palette.second, symbol: "square.fill", target: .second)
            } else {
                Button { picking = .second } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(.tint)
                        Text("Add a second place").font(.headline)
                        Spacer()
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .card()
    }

    private func row(_ name: String, color: Color, symbol: String, target: ComparePicker.Target) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.caption).foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(target == .first ? "First place" : "Second place").font(.caption).foregroundStyle(.secondary)
                Text(name).font(.headline).lineLimit(2)
            }
            Spacer(minLength: 8)
            Button("Change") { picking = target }
                .buttonStyle(.glass)
                .controlSize(.small)
                .accessibilityLabel("Change \(target == .first ? "first" : "second") place")
        }
    }
}

/// The two-series key, shown above each chart. Text stays in text colours.
struct CompareLegend: View {
    let names: CompareNames
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            item(names.a, Palette.first, "circle.fill")
            item(names.b, Palette.second, "square.fill")
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }
    private func item(_ name: String, _ color: Color, _ symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 9)).foregroundStyle(color)
            Text(name).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

// MARK: Results

private struct CompareResults: View {
    let a: CompareScreen.Side
    let b: CompareScreen.Side
    let names: CompareNames
    let month: String
    @Environment(AppState.self) private var state

    var body: some View {
        SectionCard("At a glance") {
            CompareLegend(names: names)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                Divider()
                stat("Crimes", Fmt.num(a.crimes.count), Fmt.num(b.crimes.count))
                stat("Stop and searches", a.stops.map { Fmt.num($0.count) } ?? "–", b.stops.map { Fmt.num($0.count) } ?? "–")
                stat("Under investigation", share(a.crimes) { $0.outcomeStatus?.category == "Under investigation" },
                     share(b.crimes) { $0.outcomeStatus?.category == "Under investigation" })
                stat("Searches ending in arrest", stopShare(a.stops) { ($0.outcomeText ?? "").lowercased().hasPrefix("arrest") },
                     stopShare(b.stops) { ($0.outcomeText ?? "").lowercased().hasPrefix("arrest") })
                stat("Neighbourhood", a.hood ?? "–", b.hood ?? "–", small: true)
            }
        }

        SectionCard("Crimes by category", subtitle: "Number of crimes, \(Fmt.month(month))") {
            CompareLegend(names: names)
            PairedBars(rows: pairRows(a.crimes, b.crimes, limit: 8, key: \.category, label: state.categoryName), names: names) { Fmt.num(Int($0)) }
        }

        SectionCard("Latest outcome", subtitle: "Share of each place's crimes, so different totals compare fairly") {
            CompareLegend(names: names)
            PairedBars(rows: pairRows(a.crimes, b.crimes, limit: 6, key: \.outcomeLabel, asShare: true), names: names) { "\(Int($0.rounded()))%" }
        }

        SectionCard("Stop and search", subtitle: "What officers were looking for, \(Fmt.month(month))") {
            if a.stops == nil && b.stops == nil {
                Text("Neither force published stop and search for this month.").foregroundStyle(.secondary)
            } else {
                CompareLegend(names: names)
                PairedBars(rows: pairRows(a.stops ?? [], b.stops ?? [], limit: 6, key: { $0.objectOfSearch ?? "Not recorded" }), names: names) { Fmt.num(Int($0)) }
                if a.stops == nil || b.stops == nil {
                    Text("\(a.stops == nil ? names.a : names.b): not published this month.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func stat(_ label: String, _ x: String, _ y: String, small: Bool = false) -> some View {
        GridRow {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Text(x).font(small ? .footnote.weight(.semibold) : .headline).monospacedDigit()
                .multilineTextAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
            Text(y).font(small ? .footnote.weight(.semibold) : .headline).monospacedDigit()
                .multilineTextAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(names.a) \(x), \(names.b) \(y)")
    }

    private func share(_ l: [Crime], _ test: (Crime) -> Bool) -> String {
        l.isEmpty ? "–" : Fmt.pct(l.filter(test).count, l.count)
    }

    private func stopShare(_ l: [StopSearch]?, _ test: (StopSearch) -> Bool) -> String {
        guard let l, !l.isEmpty else { return "–" }
        return Fmt.pct(l.filter(test).count, l.count)
    }

    /// The top keys by combined count, with each place's count (or share of its own total).
    private func pairRows<T>(_ x: [T], _ y: [T], limit: Int, key: (T) -> String,
                             label: (String) -> String = { $0 }, asShare: Bool = false) -> [PairRow] {
        let cx = Dictionary(uniqueKeysWithValues: countBy(x, key).map { ($0.key, $0.value) })
        let cy = Dictionary(uniqueKeysWithValues: countBy(y, key).map { ($0.key, $0.value) })
        let keys = Set(cx.keys).union(cy.keys)
            .sorted { (cx[$0, default: 0] + cy[$0, default: 0], $1) > (cx[$1, default: 0] + cy[$1, default: 0], $0) }
            .prefix(limit)
        func v(_ n: Int, _ total: Int) -> Double { asShare ? (total == 0 ? 0 : Double(n) * 100 / Double(total)) : Double(n) }
        return keys.map { k in
            PairRow(id: k, label: label(k), a: v(cx[k, default: 0], x.count), b: v(cy[k, default: 0], y.count))
        }
    }
}

struct PairRow: Identifiable {
    let id: String
    let label: String
    let a: Double
    let b: Double
}

/// Grouped horizontal bars: one blue and one orange bar per row on a shared scale, each with its value.
private struct PairedBars: View {
    let rows: [PairRow]
    let names: CompareNames
    let format: (Double) -> String

    var body: some View {
        if rows.isEmpty {
            Text("Nothing recorded at either place this month.").foregroundStyle(.secondary)
        } else {
            let maxV = max(rows.map { max($0.a, $0.b) }.max() ?? 0, 1)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(rows) { r in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(r.label).font(.subheadline).lineLimit(2)
                        bar(r.a, maxV, Palette.first)
                        bar(r.b, maxV, Palette.second)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(r.label): \(names.a) \(format(r.a)), \(names.b) \(format(r.b))")
                }
            }
        }
    }

    private func bar(_ v: Double, _ maxV: Double, _ color: Color) -> some View {
        HStack(spacing: 8) {
            GeometryReader { g in
                UnevenRoundedRectangle(cornerRadii: .init(bottomTrailing: 4, topTrailing: 4), style: .continuous)
                    .fill(color)
                    .frame(width: v > 0 ? max(3, g.size.width * v / maxV) : 0)
            }
            .frame(height: 10)
            Text(format(v)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .frame(minWidth: 44, alignment: .trailing)
        }
    }
}

// MARK: Trend

private struct CompareTrend: View {
    let a: Place
    let b: Place
    let names: CompareNames
    @Environment(AppState.self) private var state

    struct Point: Identifiable, Sendable {
        let series: String
        let month: String
        let date: Date
        let value: Int
        var id: String { series + month }
    }

    var body: some View {
        let span = Array(state.monthsUpToSelected(6).reversed())
        let names = names
        let a = a, b = b
        Loader(id: "\(CompareScreen.key(a, span.last ?? ""))|\(CompareScreen.key(b, span.last ?? ""))trend", loadingText: "Loading six months for both places…") {
            try await withThrowingTaskGroup(of: Point?.self) { group in
                for m in span {
                    for (p, name) in [(a, names.a), (b, names.b)] {
                        group.addTask {
                            guard let n = try? await PoliceAPI.shared.crimeCount(p.coordinate, month: m) else { return nil }
                            return Point(series: name, month: m, date: Fmt.monthDate(m) ?? .now, value: n)
                        }
                    }
                }
                var out: [Point] = []
                for try await p in group { if let p { out.append(p) } }
                return out.sorted { $0.month < $1.month }
            }
        } content: { points in
            CompareTrendChart(points: points, names: names)
        }
    }
}

private struct CompareTrendChart: View {
    let points: [CompareTrend.Point]
    let names: CompareNames
    @State private var selected: Date?

    private var months: [Date] { Array(Set(points.map(\.date))).sorted() }

    private var current: Date? {
        guard let selected else { return nil }
        return months.min { abs($0.timeIntervalSince(selected)) < abs($1.timeIntervalSince(selected)) }
    }

    private func value(_ series: String, _ date: Date) -> Int? {
        points.first { $0.series == series && $0.date == date }?.value
    }

    var body: some View {
        SectionCard("Monthly total", subtitle: "Crimes within a mile of each place, over six months") {
            if points.isEmpty {
                Text("No data for these months.").foregroundStyle(.secondary)
            } else {
                CompareLegend(names: names)
                chart
            }
        }
    }

    private var chart: some View {
        let lastA = points.last { $0.series == names.a }
        let lastB = points.last { $0.series == names.b }
        let aOnTop = (lastA?.value ?? 0) >= (lastB?.value ?? 0)
        return Chart {
            ForEach(points) { p in
                LineMark(x: .value("Month", p.date, unit: .month), y: .value("Crimes", p.value))
                    .foregroundStyle(by: .value("Place", p.series))
                    .symbol(by: .value("Place", p.series))
                    .symbolSize(current == p.date ? 110 : 60)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                    .interpolationMethod(.monotone)
            }
            // End labels: the value at the latest month, placed so the two don't collide.
            if let lastA {
                PointMark(x: .value("Month", lastA.date, unit: .month), y: .value("Crimes", lastA.value))
                    .opacity(0)
                    .annotation(position: aOnTop ? .top : .bottom, spacing: 6) { endLabel(lastA.value) }
            }
            if let lastB {
                PointMark(x: .value("Month", lastB.date, unit: .month), y: .value("Crimes", lastB.value))
                    .opacity(0)
                    .annotation(position: aOnTop ? .bottom : .top, spacing: 6) { endLabel(lastB.value) }
            }
            if let c = current {
                RuleMark(x: .value("Month", c, unit: .month))
                    .foregroundStyle(.secondary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartYScale(domain: 0...(Double(points.map(\.value).max() ?? 1) * 1.6))
        .chartOverlay { proxy in
            // Drawn outside the chart's own layer so the material can blur what is behind it.
            GeometryReader { geo in
                if let c = current, let px = proxy.position(forX: c), let plot = proxy.plotFrame {
                    let f = geo[plot]
                    let w: CGFloat = 210, h: CGFloat = 78
                    VStack(alignment: .leading, spacing: 3) {
                        Text(c.formatted(.dateTime.month(.wide).year())).font(.caption).foregroundStyle(.secondary)
                        readout(names.a, value(names.a, c), Palette.first, "circle.fill")
                        readout(names.b, value(names.b, c), Palette.second, "square.fill")
                    }
                    .padding(.horizontal, 10)
                    .frame(width: w, height: h, alignment: .leading)
                    .background(.ultraThinMaterial, in: .rect(cornerRadius: 12, style: .continuous))
                    .position(x: min(max(f.minX + px, f.minX + w / 2), f.maxX - w / 2), y: f.minY + h / 2)
                }
            }
            .allowsHitTesting(false)
        }
        .chartForegroundStyleScale(domain: [names.a, names.b], range: [Palette.first, Palette.second])
        .chartSymbolScale(domain: [names.a, names.b], range: [BasicChartSymbolShape.circle, .square])
        .chartLegend(.hidden)
        .chartXSelection(value: $selected)
        .chartXAxis {
            AxisMarks(values: months) { _ in
                AxisValueLabel(format: .dateTime.month(.abbreviated), centered: false)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel()
            }
        }
        .frame(height: 260)
        .accessibilityChartDescriptor(self)
    }

    private func endLabel(_ v: Int) -> some View {
        Text(Fmt.num(v)).font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
    }

    private func readout(_ name: String, _ v: Int?, _ color: Color, _ symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 8)).foregroundStyle(color)
            Text(v.map(Fmt.num) ?? "–").font(.subheadline.weight(.semibold)).monospacedDigit()
            Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

extension CompareTrendChart: AXChartDescriptorRepresentable {
    func makeChartDescriptor() -> AXChartDescriptor {
        let maxV = Double(points.map(\.value).max() ?? 1)
        let labels = months.map { $0.formatted(.dateTime.month(.wide).year()) }
        let series = [names.a, names.b].map { name in
            AXDataSeriesDescriptor(name: name, isContinuous: true, dataPoints: points.filter { $0.series == name }.map {
                AXDataPoint(x: $0.date.formatted(.dateTime.month(.wide).year()), y: Double($0.value))
            })
        }
        return AXChartDescriptor(
            title: "Monthly crime total, two places", summary: nil,
            xAxis: AXCategoricalDataAxisDescriptor(title: "Month", categoryOrder: labels),
            yAxis: AXNumericDataAxisDescriptor(title: "Crimes", range: 0...maxV, gridlinePositions: []) { "\(Int($0)) crimes" },
            additionalAxes: [], series: series)
    }
}

// MARK: Picker

/// Choose either place: postcodes, coordinates, Apple Maps suggestions or a sample.
struct ComparePicker: View {
    enum Target: String, Identifiable { case first, second; var id: String { rawValue } }
    let target: Target

    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var completer = PlaceCompleter()
    @State private var quick: [Place] = []
    @State private var busy = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                if !quick.isEmpty {
                    Section("Postcode or coordinates") {
                        ForEach(quick, id: \.self) { p in
                            Button(p.name) { pick(p) }.tint(.primary)
                        }
                    }
                }
                if !completer.results.isEmpty {
                    Section("Apple Maps") {
                        ForEach(completer.results, id: \.self) { r in
                            Button {
                                Task { await resolve(r) }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.title)
                                    if !r.subtitle.isEmpty { Text(r.subtitle).font(.footnote).foregroundStyle(.secondary) }
                                }
                            }
                            .tint(.primary)
                        }
                    }
                } else if completer.isSearching {
                    HStack { ProgressView(); Text("Searching Apple Maps…").foregroundStyle(.secondary) }
                }
                if failed {
                    Text("Apple Maps couldn't find that place.").foregroundStyle(.secondary)
                }
                Section("Try") {
                    ForEach(Place.samples, id: \.self) { p in
                        Button(p.name) { pick(p) }.tint(.primary)
                    }
                }
            }
            .disabled(busy)
            .overlay { if busy { ProgressView().controlSize(.large) } }
            .navigationTitle(target == .first ? "First place" : "Second place")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Place, postcode or lat, lng")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        .onChange(of: query) { failed = false; completer.update(query) }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(300))
            quick = await Geocoder.quickResults(for: query)
        }
    }

    private func pick(_ p: Place) {
        switch target {
        case .first: state.place = p
        case .second: state.comparePlace = p
        }
        dismiss()
    }

    private func resolve(_ r: MKLocalSearchCompletion) async {
        busy = true; defer { busy = false }
        if let p = try? await Geocoder.resolve(r) { pick(p) } else { failed = true }
    }
}
