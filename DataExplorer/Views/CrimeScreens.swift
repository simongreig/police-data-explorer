import SwiftUI
import Charts
import MapKit

private let radiusNote = "Within about a mile. Locations are approximate, snapped to the nearest anonymous map point."

// MARK: Crime overview

struct CrimeScreen: View {
    @Environment(AppState.self) private var state
    @Environment(\.zoomNamespace) private var ns
    @Namespace private var fallbackNS

    var body: some View {
        NeedsMonth { month in
            Page {
                Loader(id: state.dataKey, loadingText: "Fetching crimes…") {
                    try await PoliceAPI.shared.crimes(state.coordinate, month: month)
                } content: { list in
                    content(list, month)
                }
                TrendCard()
            }
            .navigationTitle("Crime")
            .navigationSubtitle(state.place.name)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder private func content(_ list: [Crime], _ month: String) -> some View {
        let byCat = countBy(list, \.category)
        let open = list.filter { $0.outcomeStatus?.category == "Under investigation" }.count
        let none = list.filter { $0.outcomeStatus == nil }.count
        StatGrid(stats: [
            Stat(value: Fmt.num(list.count), label: "crimes recorded, \(Fmt.month(month))"),
            Stat(value: byCat.first.map { state.categoryName($0.key) } ?? "–", label: byCat.first.map { "most common · \(Fmt.pct($0.value, list.count))" } ?? "most common"),
            Stat(value: Fmt.pct(open, list.count), label: "still under investigation"),
            Stat(value: Fmt.pct(none, list.count), label: "have no outcome (mostly anti-social behaviour)"),
        ])
        SectionCard("Crimes by category", subtitle: "\(Fmt.plural(list.count, "crime")) · tap a category to drill in") {
            BarList(rows: barRows(byCat, label: state.categoryName), total: list.count, empty: "No crimes recorded here this month.") { Route.crimeCategory($0.key) }
        }
        SectionCard("Latest outcome", subtitle: "Status of each crime as of the latest update") {
            BarList(rows: barRows(countBy(list, \.outcomeLabel), limit: 6), total: list.count)
        }
        MapCard(title: "Where crime was recorded", subtitle: radiusNote, model: crimeMap(list), ns: ns ?? fallbackNS)
    }

    private func crimeMap(_ list: [Crime]) -> MapModel {
        MapModel(points: MapModel.group(list, location: \.location, line: { _ in nil }, summarise: { items in
            countBy(items, \.category).prefix(6).map { "\(state.categoryName($0.key)): \($0.value)" }
        }, records: { items in items.map { c in
            PointRecord(id: "\(c.id)", title: state.categoryName(c.category), subtitle: c.outcomeLabel,
                        details: [c.month.map { "Reported \(Fmt.month($0))" }, c.location?.streetName].compactMap { $0 },
                        persistentId: c.hasTracking ? c.persistentId : nil)
        } }), centre: state.place)
    }
}

/// Six months of totals as a line. One series, so no legend; touch to read a value.
private struct TrendCard: View {
    @Environment(AppState.self) private var state

    struct Point: Identifiable { let month: String; let date: Date; let value: Int?; var id: String { month } }

    var body: some View {
        let span = Array(state.monthsUpToSelected(6).reversed())
        Loader(id: state.dataKey + "trend", loadingText: "Loading six months of data…") {
            try await withThrowingTaskGroup(of: (String, Int?).self) { group in
                for m in span { group.addTask { (m, try? await PoliceAPI.shared.crimeCount(state.coordinate, month: m)) } }
                var out: [String: Int?] = [:]
                for try await (m, v) in group { out[m] = v }
                return span.map { Point(month: $0, date: Fmt.monthDate($0) ?? .now, value: out[$0] ?? nil) }
            }
        } content: { points in
            TrendChart(points: points)
        }
    }
}

private struct TrendChart: View {
    let points: [TrendCard.Point]
    @State private var selected: Date?

    private var current: TrendCard.Point? {
        guard let selected else { return nil }
        return points.min { abs($0.date.timeIntervalSince(selected)) < abs($1.date.timeIntervalSince(selected)) }
    }

    var body: some View {
        let valid = points.filter { $0.value != nil }
        SectionCard("Monthly total",
                    subtitle: points.first.map { "Crimes in the same area, \(Fmt.month($0.month, short: true)) to \(Fmt.month(points.last!.month, short: true))" }) {
            if valid.isEmpty {
                Text("No data for these months.").foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(valid) { p in
                        AreaMark(x: .value("Month", p.date, unit: .month), y: .value("Crimes", p.value!))
                            .foregroundStyle(LinearGradient(colors: [Color.accentColor.opacity(0.22), Color.accentColor.opacity(0)], startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Month", p.date, unit: .month), y: .value("Crimes", p.value!))
                            .foregroundStyle(Color.accentColor)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                            .interpolationMethod(.monotone)
                        PointMark(x: .value("Month", p.date, unit: .month), y: .value("Crimes", p.value!))
                            .foregroundStyle(Color.accentColor)
                            .symbolSize(current?.id == p.id ? 120 : 50)
                    }
                    if let c = current {
                        RuleMark(x: .value("Month", c.date, unit: .month))
                            .foregroundStyle(.secondary.opacity(0.5))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                    }
                }
                .chartYScale(domain: 0...(Double(valid.compactMap(\.value).max() ?? 1) * 1.45))
                .chartOverlay { proxy in
                    // Drawn outside the chart's own layer so the material can blur what is behind it.
                    GeometryReader { geo in
                        if let c = current, let v = c.value, let px = proxy.position(forX: c.date), let plot = proxy.plotFrame {
                            let f = geo[plot]
                            let w: CGFloat = 150, h: CGFloat = 54
                            VStack(spacing: 2) {
                                Text(Fmt.month(c.month)).font(.caption).foregroundStyle(.secondary)
                                Text(Fmt.num(v)).font(.headline).monospacedDigit()
                            }
                            .frame(width: w, height: h)
                            .background(.ultraThinMaterial, in: .rect(cornerRadius: 12, style: .continuous))
                            .position(x: min(max(f.minX + px, f.minX + w / 2), f.maxX - w / 2), y: f.minY + h / 2)
                        }
                    }
                    .allowsHitTesting(false)
                }
                .chartXSelection(value: $selected)
                .chartXAxis {
                    AxisMarks(values: valid.map(\.date)) { _ in
                        AxisValueLabel(format: .dateTime.month(.abbreviated), centered: false)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { _ in
                        AxisGridLine().foregroundStyle(.quaternary)
                        AxisValueLabel()
                    }
                }
                .frame(height: 220)
                .accessibilityChartDescriptor(self)
            }
        }
    }
}

extension TrendChart: AXChartDescriptorRepresentable {
    func makeChartDescriptor() -> AXChartDescriptor {
        let valid = points.filter { $0.value != nil }
        let maxV = Double(valid.compactMap(\.value).max() ?? 1)
        return AXChartDescriptor(
            title: "Monthly crime total", summary: nil,
            xAxis: AXCategoricalDataAxisDescriptor(title: "Month", categoryOrder: valid.map { Fmt.month($0.month) }),
            yAxis: AXNumericDataAxisDescriptor(title: "Crimes", range: 0...maxV, gridlinePositions: []) { "\(Int($0)) crimes" },
            additionalAxes: [],
            series: [AXDataSeriesDescriptor(name: "Crimes", isContinuous: true, dataPoints: valid.map { AXDataPoint(x: Fmt.month($0.month), y: Double($0.value!)) })])
    }
}

// MARK: Category drill-in

struct CrimeCategoryScreen: View {
    let slug: String
    @Environment(AppState.self) private var state
    @Environment(\.zoomNamespace) private var ns
    @Namespace private var fallbackNS

    var body: some View {
        let name = state.categoryName(slug)
        NeedsMonth { month in
            Page {
                Loader(id: state.dataKey, loadingText: "Fetching \(name.lowercased())…") {
                    try await PoliceAPI.shared.crimes(state.coordinate, month: month)
                } content: { all in
                    let list = slug == "all-crime" ? all : all.filter { $0.category == slug }
                    content(list, all: all, name: name)
                }
            }
            .navigationTitle(name)
            .navigationSubtitle(state.place.name)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder private func content(_ list: [Crime], all: [Crime], name: String) -> some View {
        let by = Dictionary(uniqueKeysWithValues: countBy(list) { $0.outcomeStatus?.category ?? "none" }.map { ($0.key, $0.value) })
        let noSuspect = (by["Investigation complete; no suspect identified"] ?? 0) + (by["Unable to prosecute suspect"] ?? 0)
        let resolved = by.filter { $0.key.range(of: "court|charged|sentenced|cautioned|caution|penalty|resolution", options: [.regularExpression, .caseInsensitive]) != nil }.values.reduce(0, +)
        StatGrid(stats: [
            Stat(value: Fmt.num(list.count), label: "\(name.lowercased()) · \(Fmt.pct(list.count, all.count)) of all crime"),
            Stat(value: Fmt.pct(by["Under investigation"] ?? 0, list.count), label: "still under investigation"),
            Stat(value: Fmt.pct(noSuspect, list.count), label: "closed with no suspect or unable to prosecute"),
            Stat(value: Fmt.pct(resolved, list.count), label: "reached court, caution or local resolution"),
        ])
        SectionCard("Outcomes", subtitle: "Latest status of each crime") {
            BarList(rows: barRows(countBy(list, \.outcomeLabel)), total: list.count, empty: "No \(name.lowercased()) recorded here this month.")
        }
        SectionCard("Where it happens", subtitle: "Top locations (approximate, anonymised)") {
            BarList(rows: barRows(countBy(list) { $0.location?.streetName ?? "Unknown location" }, limit: 8), empty: "No locations.")
        }
        MapCard(title: "Map", subtitle: radiusNote,
                model: MapModel(points: MapModel.group(list, location: \.location, line: { _ in nil }, summarise: { items in
                    countBy(items, \.outcomeLabel).prefix(6).map { "\($0.key): \($0.value)" }
                }, records: { items in items.map { c in
                        PointRecord(id: "\(c.id)", title: state.categoryName(c.category), subtitle: c.outcomeLabel,
                                    details: [c.month.map { "Reported \(Fmt.month($0))" }, c.location?.streetName].compactMap { $0 },
                                    persistentId: c.hasTracking ? c.persistentId : nil)
                    } }), centre: state.place),
                ns: ns ?? fallbackNS)
        RecordsCard(list: list)
    }
}

/// Individual records, 25 at a time, each with a live outcome history.
private struct RecordsCard: View {
    let list: [Crime]
    @Environment(AppState.self) private var state
    @State private var shown = 25
    @State private var expanded: Set<Int> = []

    var body: some View {
        let tracked = list.filter(\.hasTracking).count
        SectionCard("Individual records", subtitle: "\(Fmt.plural(list.count, "record")), \(Fmt.num(tracked)) with outcome tracking. Open one to see its outcome history.") {
            if list.isEmpty {
                Text("No records.").foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(list.prefix(shown)) { c in
                        RecordRow(crime: c, isOpen: expanded.contains(c.id)) {
                            withAnimation(.snappy) {
                                if expanded.contains(c.id) { expanded.remove(c.id) } else { expanded.insert(c.id) }
                            }
                        }
                        if c.id != list.prefix(shown).last?.id { Divider() }
                    }
                }
                if shown < list.count {
                    Button("Show more (\(Fmt.num(list.count - shown)) left)") { withAnimation { shown += 25 } }
                        .buttonStyle(.glass)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

private struct RecordRow: View {
    let crime: Crime
    let isOpen: Bool
    let toggle: () -> Void
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: toggle) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(state.categoryName(crime.category)).font(.subheadline.weight(.semibold))
                        Text(crime.location?.streetName ?? "–").font(.footnote).foregroundStyle(.secondary)
                        Text(crime.outcomeLabel).font(.footnote)
                    }
                    Spacer(minLength: 8)
                    if crime.hasTracking {
                        Image(systemName: "chevron.down")
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                            .foregroundStyle(.tint)
                            .padding(.top, 2)
                    } else {
                        Text("No tracking").font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!crime.hasTracking)
            .accessibilityHint(crime.hasTracking ? "Shows the outcome history" : "")

            if isOpen, let pid = crime.persistentId {
                Loader(id: pid, loadingText: "Fetching outcome history…") {
                    try await PoliceAPI.shared.outcomes(for: pid)?.outcomes ?? []
                } content: { outs in
                    OutcomeTimeline(outcomes: outs, pid: pid)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, 10)
    }
}

struct OutcomeTimeline: View {
    let outcomes: [CrimeOutcomes.Outcome]
    let pid: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if outcomes.isEmpty {
                Text("No outcomes recorded yet.").font(.footnote).foregroundStyle(.secondary)
            } else {
                ForEach(Array(outcomes.enumerated()), id: \.offset) { i, o in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: i == outcomes.count - 1 ? "largecircle.fill.circle" : "circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.tint)
                            .padding(.top, 3)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(o.category?.name ?? "–").font(.footnote.weight(.semibold))
                            Text(Fmt.month(o.date)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemGroupedBackground), in: .rect(cornerRadius: 16, style: .continuous))
    }
}
