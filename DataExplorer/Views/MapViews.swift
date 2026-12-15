import SwiftUI
import MapKit

/// One crime or stop and search recorded at a map point.
struct PointRecord: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    var details: [String] = []
    /// Set for crimes that have an outcome history to fetch.
    var persistentId: String?
}

/// One anonymised map point with everything recorded there.
struct MapPoint: Identifiable, Hashable {
    let id: String
    let latitude: Double
    let longitude: Double
    let title: String
    let count: Int
    let lines: [String]
    var records: [PointRecord] = []
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

/// What a map shows: points, the search circle, and an optional neighbourhood boundary.
struct MapModel: Hashable {
    var points: [MapPoint] = []
    var centre: Place
    var showSearchCircle = true
    var boundary: [CLLocationCoordinate2D] = []
    var noun = "crime"
    var nounPlural = "crimes"

    static func == (a: MapModel, b: MapModel) -> Bool {
        a.points == b.points && a.centre == b.centre && a.boundary.count == b.boundary.count && a.noun == b.noun
    }
    func hash(into h: inout Hasher) { h.combine(points); h.combine(centre); h.combine(boundary.count) }

    /// Region that fits the boundary, or a mile around the centre.
    var region: MKCoordinateRegion {
        if boundary.count > 2 {
            let lats = boundary.map(\.latitude), lngs = boundary.map(\.longitude)
            let (minLa, maxLa, minLo, maxLo) = (lats.min()!, lats.max()!, lngs.min()!, lngs.max()!)
            return MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: (minLa + maxLa) / 2, longitude: (minLo + maxLo) / 2),
                span: MKCoordinateSpan(latitudeDelta: (maxLa - minLa) * 1.25, longitudeDelta: (maxLo - minLo) * 1.25))
        }
        return MKCoordinateRegion(center: centre.coordinate, latitudinalMeters: 3800, longitudinalMeters: 3800)
    }

    /// Group items that share an anonymised point.
    static func group<T>(_ items: [T], location: (T) -> PointLocation?, line: (T) -> String?, summarise: ([T]) -> [String], records: ([T]) -> [PointRecord] = { _ in [] }) -> [MapPoint] {
        var groups: [String: (PointLocation, [T])] = [:]
        for item in items {
            guard let loc = location(item), let c = loc.coordinate else { continue }
            let key = "\(c.latitude),\(c.longitude)"
            groups[key, default: (loc, [])].1.append(item)
        }
        return groups.map { key, value in
            let c = value.0.coordinate!
            return MapPoint(id: key, latitude: c.latitude, longitude: c.longitude, title: value.0.streetName,
                            count: value.1.count, lines: summarise(value.1), records: records(value.1))
        }.sorted { $0.count > $1.count }
    }
}

enum MapLook: String, CaseIterable, Identifiable {
    case standard = "Standard", muted = "Muted", hybrid = "Hybrid", satellite = "Satellite"
    var id: String { rawValue }
    var style: MapStyle {
        switch self {
        case .standard: .standard(elevation: .realistic, pointsOfInterest: .excludingAll)
        case .muted: .standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll)
        case .hybrid: .hybrid(elevation: .realistic, pointsOfInterest: .excludingAll)
        case .satellite: .imagery(elevation: .realistic)
        }
    }
    var symbol: String {
        switch self {
        case .standard: "map"
        case .muted: "map.fill"
        case .hybrid: "square.2.layers.3d"
        case .satellite: "globe.europe.africa.fill"
        }
    }
}

/// The Apple Maps content shared by the inline card and the full-screen map.
struct DataMap: View {
    let model: MapModel
    @Binding var position: MapCameraPosition
    @Binding var selection: String?
    var interactive = true
    var look: MapLook = .muted

    var body: some View {
        Map(position: $position, interactionModes: interactive ? .all : [], selection: $selection) {
            if model.boundary.count > 2 {
                MapPolygon(coordinates: model.boundary)
                    .foregroundStyle(Color.accentColor.opacity(0.18))
                    .stroke(Color.accentColor, lineWidth: 2.5)
            }
            if model.showSearchCircle {
                MapCircle(center: model.centre.coordinate, radius: 1609)
                    .foregroundStyle(.clear)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
            }
            ForEach(model.points) { p in
                Annotation(p.title, coordinate: p.coordinate, anchor: .center) {
                    PointDot(count: p.count, selected: selection == p.id)
                }
                .annotationTitles(.hidden)
                .tag(p.id)
            }
            Marker(model.centre.name, systemImage: "mappin", coordinate: model.centre.coordinate)
                .tint(.red)
        }
        .mapStyle(look.style)
    }
}

/// A point sized by how many records share it. 2pt surface ring keeps overlapping dots apart.
struct PointDot: View {
    let count: Int
    var selected = false
    var size: CGFloat { min(40, 12 + sqrt(CGFloat(count)) * 4) }
    var body: some View {
        Circle()
            .fill(selected ? Palette.highlight : Color.accentColor.opacity(0.82))
            .frame(width: size, height: size)
            .overlay(Circle().stroke(.background, lineWidth: 2))
            .overlay {
                if count > 1, size >= 22 {
                    Text("\(count)").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).monospacedDigit()
                }
            }
            .scaleEffect(selected ? 1.25 : 1)
            .shadow(color: .black.opacity(0.2), radius: selected ? 4 : 1, y: 1)
            .animation(.snappy, value: selected)
            .accessibilityLabel("\(count) records")
    }
}

/// The selected point's details, floating on glass over the map.
struct PointDetail: View {
    let point: MapPoint
    let model: MapModel
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(point.title).font(.headline).lineLimit(2)
                    Text(Fmt.plural(point.count, model.noun, model.nounPlural)).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.bold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Close")
            }
            if point.records.isEmpty {
                ForEach(point.lines.prefix(6), id: \.self) { line in
                    Text(line).font(.footnote).lineLimit(2)
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(point.records.prefix(40).enumerated()), id: \.element.id) { i, r in
                            if i > 0 { Divider() }
                            PointRecordRow(record: r)
                        }
                        if point.records.count > 40 {
                            Text("and \(Fmt.num(point.records.count - 40)) more here").font(.footnote).foregroundStyle(.secondary).padding(.top, 8)
                        }
                    }
                }
                .frame(maxHeight: 260)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 28, style: .continuous))
    }
}

/// One record at a point. Crimes with tracking open to show their outcome history.
private struct PointRecordRow: View {
    let record: PointRecord
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.snappy) { open.toggle() }
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.title).font(.subheadline.weight(.semibold))
                        Text(record.subtitle).font(.footnote)
                        ForEach(record.details, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 8)
                    if record.persistentId != nil {
                        Image(systemName: "chevron.down")
                            .rotationEffect(.degrees(open ? 180 : 0))
                            .foregroundStyle(.tint)
                            .padding(.top, 2)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(record.persistentId == nil)
            if open, let pid = record.persistentId {
                Loader(id: pid, loadingText: "Fetching outcome history…") {
                    try await PoliceAPI.shared.outcomes(for: pid)?.outcomes ?? []
                } content: { outs in
                    OutcomeTimeline(outcomes: outs, pid: pid)
                }
            }
        }
        .padding(.vertical, 8)
    }
}

/// A map inside a card. Tap the expand button for the full-screen map.
struct MapCard: View {
    let title: String
    let subtitle: String
    let model: MapModel
    var ns: Namespace.ID
    /// When false the map is a static preview, so dragging over it scrolls the page.
    /// The expand button still opens the full interactive map.
    var interactive = true

    @State private var position: MapCameraPosition = .automatic
    @State private var selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
            }
            ZStack(alignment: .topTrailing) {
                DataMap(model: model, position: $position, selection: $selection, interactive: interactive)
                    .frame(height: 320)
                    .clipShape(.rect(cornerRadius: 18, style: .continuous))
                NavigationLink(value: Route.map(title, model)) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.body.weight(.semibold))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .padding(10)
                .accessibilityLabel("Open full-screen map")
            }
            .matchedTransitionSource(id: "map-\(title)", in: ns)
            if let id = selection, let p = model.points.first(where: { $0.id == id }) {
                PointDetail(point: p, model: model) { selection = nil }
                    .transition(.blurReplace)
            }
        }
        .animation(.snappy, value: selection)
        .card()
        .onAppear { position = .region(model.region) }
        .onChange(of: model) { position = .region(model.region); selection = nil }
    }
}

/// The full-screen Apple Maps view with map controls, styles and Look Around.
struct FullMapScreen: View {
    let title: String
    let model: MapModel

    @State private var position: MapCameraPosition = .automatic
    @State private var selection: String?
    @State private var look: MapLook = .standard
    @State private var scene: MKLookAroundScene?
    @Namespace private var mapScope

    private var selected: MapPoint? { selection.flatMap { id in model.points.first { $0.id == id } } }

    var body: some View {
        DataMap(model: model, position: $position, selection: $selection, look: look)
            .mapControls {
                MapUserLocationButton()
                MapCompass()
                MapPitchToggle()
                MapScaleView()
            }
            .safeAreaInset(edge: .bottom) {
                if let p = selected {
                    VStack(spacing: 10) {
                        if let scene {
                            LookAroundPreview(initialScene: scene, allowsNavigation: true, badgePosition: .bottomTrailing)
                                .frame(height: 150)
                                .clipShape(.rect(cornerRadius: 22, style: .continuous))
                        }
                        PointDetail(point: p, model: model) { selection = nil }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: selection)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Map style", selection: $look) {
                            ForEach(MapLook.allCases) { Label($0.rawValue, systemImage: $0.symbol).tag($0) }
                        }
                    } label: {
                        Label("Map style", systemImage: look.symbol)
                    }
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Recentre", systemImage: "scope") {
                        withAnimation { position = .region(model.region) }
                    }
                }
            }
            .onAppear { position = .region(model.region) }
            .task(id: selection) {
                scene = nil
                guard let p = selected else { return }
                scene = try? await MKLookAroundSceneRequest(coordinate: p.coordinate).scene
            }
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .ignoresSafeArea(edges: .bottom)
    }
}
