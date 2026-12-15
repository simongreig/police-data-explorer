import SwiftUI

/// Everything a navigation stack can push.
enum Route: Hashable {
    case crimeCategory(String)
    case neighbourhood(force: String, id: String)
    case forces
    case force(String)
    case availability(focus: String?)
    case compare
    case map(String, MapModel)
}

extension EnvironmentValues {
    /// Namespace for zoom transitions within the current navigation stack.
    @Entry var zoomNamespace: Namespace.ID?
}

struct RootView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        TabView(selection: $state.tab) {
            Tab("Overview", systemImage: "square.grid.2x2", value: AppTab.overview) {
                Stack(tab: .overview) { OverviewScreen() }
            }
            Tab("Crime", systemImage: "chart.bar.xaxis", value: AppTab.crime) {
                Stack(tab: .crime) { CrimeScreen() }
            }
            Tab("Stops", systemImage: "person.badge.shield.checkmark", value: AppTab.stops) {
                Stack(tab: .stops) { StopsScreen() }
            }
            Tab("Local", systemImage: "building.columns", value: AppTab.neighbourhood) {
                Stack(tab: .neighbourhood) { NeighbourhoodHereScreen() }
            }
            Tab(value: AppTab.search, role: .search) {
                SearchScreen()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: state.tab != .search) {
            PlaceAccessory()
        }
        .task { await state.loadMonths() }
        .task { await state.useCurrentLocationOnLaunch() }
    }
}

/// A navigation stack with every destination registered and a zoom namespace.
struct Stack<Root: View>: View {
    let tab: AppTab
    @ViewBuilder var root: () -> Root
    @State private var path = NavigationPath()
    @Namespace private var ns
    @Environment(AppState.self) private var state

    var body: some View {
        NavigationStack(path: $path) {
            root()
                .navigationDestination(for: Route.self) { route in
                    destination(route)
                }
        }
        .environment(\.zoomNamespace, ns)
        .onAppear(perform: takePendingRoute)
        .onChange(of: state.pendingRoute) { takePendingRoute() }
        #if DEBUG
        // Launch with `-startTab overview -startRoute forces` to open a pushed screen directly.
        .task {
            guard tab == state.tab, path.isEmpty,
                  let raw = UserDefaults.standard.string(forKey: "startRoute") else { return }
            switch raw {
            case "forces": path.append(Route.forces)
            case "availability": path.append(Route.availability(focus: nil))
            case "compare":
                if state.comparePlace == nil { state.comparePlace = Place.samples[1] }
                path.append(Route.compare)
            default:
                if raw.hasPrefix("force:") { path.append(Route.force(String(raw.dropFirst(6)))) }
                if raw.hasPrefix("category:") { path.append(Route.crimeCategory(String(raw.dropFirst(9)))) }
            }
        }
        #endif
    }

    /// Show a screen another tab asked for (Compare from Search) on top of this tab's root.
    private func takePendingRoute() {
        guard tab == .overview, let r = state.pendingRoute else { return }
        state.pendingRoute = nil
        path = NavigationPath()
        path.append(r)
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .crimeCategory(let slug): CrimeCategoryScreen(slug: slug)
        case .neighbourhood(let force, let id): NeighbourhoodScreen(force: force, id: id)
        case .forces: ForcesScreen()
        case .force(let id): ForceDetailScreen(id: id)
        case .availability(let focus): AvailabilityScreen(focus: focus)
        case .compare: CompareScreen()
        case .map(let title, let model):
            FullMapScreen(title: title, model: model)
                .navigationTransition(.zoom(sourceID: "map-\(title)", in: ns))
        }
    }
}

/// The floating Liquid Glass accessory above the tab bar: where and when.
struct PlaceAccessory: View {
    @Environment(AppState.self) private var state
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        HStack(spacing: 10) {
            Button {
                state.tab = .search
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "mappin.circle.fill").foregroundStyle(.red).font(.title3)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(state.place.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        if placement != .inline {
                            Text("Within a mile · tap to change").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Location: \(state.place.name). Change location")

            MonthMenu()
        }
        .padding(.horizontal, 14)
    }
}

/// Pick which published month to look at.
struct MonthMenu: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        Menu {
            Picker("Month", selection: Binding(get: { state.month ?? "" }, set: { state.month = $0 })) {
                ForEach(state.months, id: \.date) { m in
                    Text(Fmt.month(m.date)).tag(m.date)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "calendar")
                Text(state.month.map { Fmt.month($0, short: true) } ?? "Month")
                    .monospacedDigit()
            }
            .font(.subheadline.weight(.semibold))
        }
        .disabled(state.months.isEmpty)
        .accessibilityLabel("Month: \(Fmt.month(state.month))")
    }
}

/// Shows a loading or error state until the month list is in.
struct NeedsMonth<Content: View>: View {
    @Environment(AppState.self) private var state
    @ViewBuilder var content: (String) -> Content

    var body: some View {
        if let m = state.month {
            content(m)
        } else if let error = state.monthsError {
            Page {
                ErrorCard(message: error) { Task { await state.retryMonths() } }
            }
        } else {
            Page { LoadingCard(text: "Finding the latest published month…") }
        }
    }
}
