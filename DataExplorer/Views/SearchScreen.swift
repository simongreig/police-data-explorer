import SwiftUI
import MapKit

/// The search tab: Apple Maps suggestions, postcodes, coordinates, current location,
/// or touch and hold anywhere on the map to drop a pin. The search field floats at the bottom, over the map.
struct SearchScreen: View {
    @Environment(AppState.self) private var state
    @State private var query = ""
    @State private var completer = PlaceCompleter()
    @State private var quick: [Place] = []
    @State private var busy = false
    @State private var message: String?
    @State private var position: MapCameraPosition = .automatic
    @State private var pinned: Place?
    @FocusState private var focused: Bool

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationStack {
            ZStack {
                PickOnMap(position: $position, pinned: $pinned, busy: $busy)
                if searching {
                    results.transition(.opacity)
                }
            }
            .safeAreaInset(edge: .bottom) { bottomPanel }
            .animation(.snappy, value: searching)
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await useCurrentLocation() }
                    } label: {
                        Label("Use my location", systemImage: "location.fill")
                    }
                    .disabled(busy)
                }
            }
            .overlay(alignment: .top) {
                if let message {
                    Notice(title: "Can't use that", message: message, symbol: "exclamationmark.circle.fill", tint: .orange)
                        .padding()
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .task { try? await Task.sleep(for: .seconds(4)); withAnimation { self.message = nil } }
                }
            }
        }
        .onChange(of: query) { completer.update(query) }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(300))
            quick = await Geocoder.quickResults(for: query)
        }
        .onAppear { position = .region(MKCoordinateRegion(center: state.coordinate, latitudinalMeters: 6000, longitudinalMeters: 6000)) }
    }

    /// The search field, with the dropped-pin card or the hint just below it.
    private var bottomPanel: some View {
        GlassEffectContainer(spacing: 12) {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Place, postcode or lat, lng", text: $query)
                            .focused($focused)
                            .submitLabel(.search)
                            .autocorrectionDisabled()
                            .onSubmit { Task { await submit() } }
                            .accessibilityIdentifier("placeSearchField")
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear search")
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 50)
                    .glassEffect(.regular.interactive(), in: .capsule)

                    if focused {
                        Button {
                            query = ""
                            focused = false
                        } label: {
                            Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 50, height: 50)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .accessibilityLabel("Cancel search")
                        .transition(.scale.combined(with: .opacity))
                    }
                }

                if !searching && !focused {
                    if let p = pinned {
                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).font(.headline).lineLimit(2)
                                Text(String(format: "%.5f, %.5f", p.latitude, p.longitude)).font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                            HStack(spacing: 10) {
                                Button { compare(p) } label: {
                                    Label("Compare", systemImage: "square.split.2x1").frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.glass)
                                Button { choose(p) } label: {
                                    Text("Search here").frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.glassProminent)
                            }
                            .controlSize(.large)
                        }
                        .padding(16)
                        .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
                        .transition(.blurReplace)
                    } else {
                        Label("Search above, or touch and hold the map to drop a pin.", systemImage: "hand.tap")
                            .font(.subheadline)
                            .padding(.horizontal, 16).padding(.vertical, 12)
                            .glassEffect(.regular, in: .capsule)
                            .transition(.blurReplace)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .animation(.snappy, value: pinned)
        .animation(.snappy, value: focused)
    }

    private var results: some View {
        List {
            if !quick.isEmpty {
                Section("Postcode or coordinates") {
                    ForEach(quick, id: \.self) { p in
                        Button { choose(p) } label: {
                            Label {
                                Text(p.name)
                            } icon: {
                                Image(systemName: "number").foregroundStyle(.tint)
                            }
                        }
                        .tint(.primary)
                        .contextMenu { compareMenu(p) }
                    }
                }
            }
            Section {
                if completer.results.isEmpty {
                    if completer.isSearching { HStack { ProgressView(); Text("Searching Apple Maps…").foregroundStyle(.secondary) } }
                    else if quick.isEmpty { Text("No matches yet. Try a town, street, landmark or postcode.").foregroundStyle(.secondary) }
                } else {
                    ForEach(completer.results, id: \.self) { r in
                        Button {
                            Task { await resolve(r) }
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.title)
                                    if !r.subtitle.isEmpty { Text(r.subtitle).font(.footnote).foregroundStyle(.secondary) }
                                }
                            } icon: {
                                Image(systemName: "mappin.circle.fill").foregroundStyle(.red)
                            }
                        }
                        .tint(.primary)
                        .contextMenu {
                            Button("Compare with \(state.place.name)", systemImage: "square.split.2x1") {
                                Task { await resolve(r, compare: true) }
                            }
                        }
                    }
                }
            } header: {
                Text("Apple Maps")
            }
            Section("Try") {
                ForEach(Place.samples, id: \.self) { p in
                    Button(p.name) { choose(p) }.tint(.primary)
                        .contextMenu { compareMenu(p) }
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .disabled(busy)
        .overlay { if busy { ProgressView().controlSize(.large) } }
    }

    @ViewBuilder private func compareMenu(_ p: Place) -> some View {
        Button("Compare with \(state.place.name)", systemImage: "square.split.2x1") { compare(p) }
    }

    private func choose(_ p: Place) {
        query = ""
        pinned = nil
        focused = false
        withAnimation { state.go(to: p) }
    }

    /// Compare the current place with this one.
    private func compare(_ p: Place) {
        query = ""
        pinned = nil
        focused = false
        state.startCompare(with: p)
    }

    /// Return key: take the first postcode or coordinate match, else the first Apple Maps suggestion.
    private func submit() async {
        if let p = quick.first { choose(p); return }
        if let p = await Geocoder.quickResults(for: query).first { choose(p); return }
        if let r = completer.results.first { await resolve(r) }
    }

    private func resolve(_ r: MKLocalSearchCompletion, compare: Bool = false) async {
        busy = true; defer { busy = false }
        do {
            if let p = try await Geocoder.resolve(r) { compare ? self.compare(p) : choose(p) }
            else { withAnimation { message = "Apple Maps couldn't find that place." } }
        } catch {
            withAnimation { message = "Apple Maps couldn't find that place." }
        }
    }

    private func useCurrentLocation() async {
        busy = true; defer { busy = false }
        do {
            let c = try await LocationFinder.current()
            let name = await Geocoder.name(for: c)
            choose(Place(name: name, latitude: c.latitude, longitude: c.longitude))
        } catch {
            withAnimation { message = error.localizedDescription }
        }
    }
}

/// Touch and hold the map to drop a pin. The search screen shows the pin's card.
private struct PickOnMap: View {
    @Binding var position: MapCameraPosition
    @Binding var pinned: Place?
    @Binding var busy: Bool
    @Environment(AppState.self) private var state

    var body: some View {
        MapReader { proxy in
            Map(position: $position) {
                MapCircle(center: state.coordinate, radius: 1609)
                    .foregroundStyle(Color.accentColor.opacity(0.1))
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                Marker(state.place.name, systemImage: "mappin", coordinate: state.coordinate).tint(.red)
                if let p = pinned {
                    Marker(p.name, systemImage: "hand.point.up.left.fill", coordinate: p.coordinate).tint(.blue)
                }
            }
            .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
            .mapControls { MapCompass(); MapScaleView() }
            .gesture(
                LongPressGesture(minimumDuration: 0.4)
                    .sequenced(before: SpatialTapGesture(coordinateSpace: .local))
                    .onEnded { value in
                        if case .second(true, let tap?) = value, let c = proxy.convert(tap.location, from: .local) {
                            Task { await drop(c) }
                        }
                    }
            )
        }
        .overlay { if busy { ProgressView().controlSize(.large) } }
    }

    private func drop(_ c: CLLocationCoordinate2D) async {
        busy = true; defer { busy = false }
        pinned = Place(name: "Dropped pin", latitude: c.latitude, longitude: c.longitude)
        let name = await Geocoder.name(for: c)
        if pinned?.latitude == c.latitude { pinned?.name = name }
    }
}
