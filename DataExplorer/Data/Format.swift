import Foundation

/// Formatting shared by every screen. Month strings from the API look like "2026-10".
enum Fmt {
    static func num(_ n: Int) -> String { n.formatted() }

    static func pct(_ part: Int, _ whole: Int) -> String {
        guard whole > 0 else { return "–" }
        return (Double(part) / Double(whole)).formatted(.percent.precision(.fractionLength(0)))
    }

    static func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(num(n)) \(n == 1 ? one : (many ?? one + "s"))"
    }

    /// "2026-10" as a date in the middle of that month, so time zones never shift it.
    static func monthDate(_ ym: String) -> Date? {
        let parts = ym.prefix(7).split(separator: "-")
        guard parts.count == 2, let y = Int(parts[0]), let m = Int(parts[1]) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .gmt
        return cal.date(from: DateComponents(year: y, month: m, day: 15, hour: 12))
    }

    private static let gb = Locale(identifier: "en_GB")

    /// "2026-10" → "October 2026" (or "Oct 2026" when short).
    static func month(_ ym: String?, short: Bool = false) -> String {
        guard let ym, let d = monthDate(ym) else { return ym ?? "–" }
        return d.formatted(.dateTime.month(short ? .abbreviated : .wide).year().locale(gb))
    }

    /// "2026-10" → "Oct".
    static func monthAbbrev(_ ym: String) -> String {
        guard let d = monthDate(ym) else { return ym }
        return d.formatted(.dateTime.month(.abbreviated).locale(gb))
    }

    /// Event and priority dates come without a time zone; they are UK local time.
    static func ukDate(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = TimeZone(identifier: "Europe/London")
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd"] {
            f.dateFormat = format
            if let d = f.date(from: String(s.prefix(19))) { return d }
        }
        return ISO8601DateFormatter().date(from: s)
    }

    /// "anti-social-behaviour" → "Anti social behaviour".
    static func titleCase(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return t.prefix(1).uppercased() + t.dropFirst()
    }

    /// The API puts HTML in bios, descriptions and priorities. Show it as plain text.
    static func plain(_ html: String?) -> String {
        guard var s = html, !s.isEmpty else { return "" }
        s = s.replacingOccurrences(of: "<br\\s*/?>|</p>|</li>|</div>", with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities = ["&nbsp;": " ", "&amp;": "&", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&lt;": "<", "&gt;": ">",
                        "&pound;": "£", "&rsquo;": "’", "&lsquo;": "‘", "&ldquo;": "“", "&rdquo;": "”", "&ndash;": "–", "&mdash;": "—", "&hellip;": "…"]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        s = s.replacingOccurrences(of: "&#(\\d+);", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\n\\s*\\n+", with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Count items by a key, most common first (ties alphabetical, so order is stable).
func countBy<T>(_ items: [T], _ key: (T) -> String) -> [(key: String, value: Int)] {
    var counts: [String: Int] = [:]
    for i in items { counts[key(i), default: 0] += 1 }
    return counts.map { (key: $0.key, value: $0.value) }
        .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
}
