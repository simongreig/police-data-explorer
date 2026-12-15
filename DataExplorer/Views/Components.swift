import SwiftUI

// MARK: Loading

/// Loads a value when `id` changes and shows loading, error (with retry) or the content.
struct Loader<Value, Content: View>: View {
    let id: String
    var loadingText: String = "Loading…"
    /// Pad the loading and error cards when the Loader isn't inside a padded `Page`.
    var padded = false
    let load: () async throws -> Value
    @ViewBuilder let content: (Value) -> Content

    @State private var value: Value?
    @State private var error: String?
    @State private var loadedID: String?
    @State private var attempt = 0

    var body: some View {
        Group {
            if let value, loadedID == id {
                content(value)
            } else if let error {
                ErrorCard(message: error) { self.error = nil; attempt += 1 }
                    .padding(.horizontal, padded ? 16 : 0)
            } else {
                LoadingCard(text: loadingText)
                    .padding(.horizontal, padded ? 16 : 0)
            }
        }
        .task(id: "\(id)#\(attempt)") {
            if loadedID != id { value = nil }
            error = nil
            do {
                let v = try await load()
                // A superseded load (the id changed while it ran) must not publish its result.
                try Task.checkCancellation()
                value = v
                loadedID = id
            } catch is CancellationError {
            } catch {
                // A cancelled request (the id changed mid-flight) surfaces as URLError.cancelled, not CancellationError.
                if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
                self.error = error.localizedDescription
            }
        }
    }
}

struct LoadingCard: View {
    var text = "Loading…"
    var body: some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 80)
        .card()
        .accessibilityElement(children: .combine)
    }
}

struct ErrorCard: View {
    let message: String
    var retry: (() -> Void)?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Something went wrong", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(.orange)
            Text(message).foregroundStyle(.secondary)
            if let retry {
                Button("Try again", systemImage: "arrow.clockwise", action: retry)
                    .buttonStyle(.glass)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

// MARK: Cards

extension View {
    /// The standard content card: an opaque grouped surface. Glass is kept for controls that float.
    func card(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 24, style: .continuous))
    }
}

struct SectionCard<Content: View, Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }, @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.subtitle = subtitle; self.trailing = trailing; self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 8)
                trailing()
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// A scrolling page of cards with the grouped background.
struct Page<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) { content() }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground))
    }
}

// MARK: Stats

struct Stat: Identifiable {
    let id = UUID()
    let value: String
    let label: String
    var symbol: String?
    /// When set, tapping the tile switches to this tab.
    var tab: AppTab?
}

struct StatGrid: View {
    let stats: [Stat]
    @Environment(AppState.self) private var state

    var body: some View {
        EqualGrid(columns: 2, spacing: 12) {
            ForEach(stats) { s in
                if let tab = s.tab {
                    Button { state.tab = tab } label: { tile(s, tappable: true) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(.isLink)
                } else {
                    tile(s, tappable: false)
                }
            }
        }
    }

    private func tile(_ s: Stat, tappable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                if let symbol = s.symbol {
                    Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                }
                Spacer(minLength: 0)
                if tappable {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            Text(s.value)
                .font(.title2.weight(.bold))
                .monospacedDigit()
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            Text(s.label)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card(padding: 14)
        .contentShape(.rect(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// A grid where every cell is the same size: the column width is shared out evenly and
/// every cell gets the height of the tallest one, so no tile is smaller than the rest.
struct EqualGrid: Layout {
    var columns: Int
    var spacing: CGFloat

    private func cellWidth(_ width: CGFloat) -> CGFloat {
        (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
    }

    private func cellHeight(_ subviews: Subviews, width: CGFloat) -> CGFloat {
        let proposal = ProposedViewSize(width: cellWidth(width), height: nil)
        return max(96, subviews.map { $0.sizeThatFits(proposal).height }.max() ?? 0)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        let rows = (subviews.count + columns - 1) / columns
        let h = cellHeight(subviews, width: width)
        return CGSize(width: width, height: rows == 0 ? 0 : CGFloat(rows) * h + CGFloat(rows - 1) * spacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let w = cellWidth(bounds.width)
        let h = cellHeight(subviews, width: bounds.width)
        for (i, v) in subviews.enumerated() {
            let x = bounds.minX + CGFloat(i % columns) * (w + spacing)
            let y = bounds.minY + CGFloat(i / columns) * (h + spacing)
            v.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: w, height: h))
        }
    }
}

// MARK: Bars

struct BarRow: Identifiable, Hashable {
    var id: String { key }
    let key: String
    let label: String
    let value: Int
}

/// Horizontal bars as rows. One series, so one hue (the accent) and no legend;
/// the label and value sit beside each bar in text colours.
struct BarList<Destination: Hashable>: View {
    let rows: [BarRow]
    var total: Int?
    var empty = "Nothing recorded here this month."
    var destination: ((BarRow) -> Destination)?

    var body: some View {
        if rows.isEmpty {
            Text(empty).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            let maxValue = max(rows.map(\.value).max() ?? 1, 1)
            VStack(spacing: 10) {
                ForEach(rows) { row in
                    if let destination {
                        NavigationLink(value: destination(row)) { line(row, maxValue, chevron: true) }
                            .buttonStyle(.plain)
                    } else {
                        line(row, maxValue, chevron: false)
                    }
                }
            }
        }
    }

    private func line(_ row: BarRow, _ maxValue: Int, chevron: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.label).font(.subheadline).lineLimit(2)
                Spacer(minLength: 8)
                Text(Fmt.num(row.value)).font(.subheadline.weight(.semibold)).monospacedDigit()
                if let total { Text(Fmt.pct(row.value, total)).font(.caption).foregroundStyle(.secondary).monospacedDigit().frame(minWidth: 34, alignment: .trailing) }
                if chevron { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary) }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary.opacity(0.6))
                    Capsule().fill(.tint)
                        .frame(width: max(6, geo.size.width * CGFloat(row.value) / CGFloat(maxValue)))
                }
            }
            .frame(height: 8)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.label), \(row.value)")
        .accessibilityAddTraits(chevron ? .isButton : [])
    }
}

extension BarList where Destination == Never {
    init(rows: [BarRow], total: Int? = nil, empty: String = "Nothing recorded here this month.") {
        self.rows = rows; self.total = total; self.empty = empty; self.destination = nil
    }
}

func barRows(_ counts: [(key: String, value: Int)], limit: Int? = nil, label: (String) -> String = { $0 }) -> [BarRow] {
    let list = limit.map { Array(counts.prefix($0)) } ?? counts
    return list.map { BarRow(key: $0.key, label: label($0.key), value: $0.value) }
}

// MARK: Notices and chips

struct Notice: View {
    let title: String
    let message: String
    var symbol = "exclamationmark.triangle.fill"
    var tint: Color = .orange

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassEffect(.regular.tint(tint.opacity(0.18)), in: .rect(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// A small status badge: icon + text, never colour alone.
struct Badge: View {
    let text: String
    let symbol: String
    let tint: Color
    var body: some View {
        Label(text, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundStyle(tint)
            .background(tint.opacity(0.14), in: .capsule)
    }
}

/// Wraps chips onto as many lines as needed.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, used: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += row + spacing; row = 0 }
            x += s.width + spacing; row = max(row, s.height); used = max(used, x - spacing)
        }
        return CGSize(width: proposal.width ?? used, height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + s.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; row = max(row, s.height)
        }
    }
}

// MARK: Palette

/// Chart and map colours from the validated categorical palette, stepped for light and dark.
enum Palette {
    /// Slot 1, blue: the first place in a comparison.
    static let first = Color(light: 0x257DE0, dark: 0x338CED)
    /// Slot 2, orange: the second place in a comparison, and a selected map point.
    static let second = Color(light: 0xF47230, dark: 0xE76624)
    static let highlight = second
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        func ui(_ v: UInt32) -> UIColor {
            UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        }
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? ui(dark) : ui(light) })
    }
}
