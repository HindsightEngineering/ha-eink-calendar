import Foundation

/// A calendar day, written "2026-12-27" the way Home Assistant sends it.
///
/// Days are kept as text-shaped values instead of `Date`s on purpose. A
/// `Date` is a moment, and an all-day event stored as a moment slides to the
/// day before as soon as a time zone or daylight saving gets involved.
struct Day: Hashable, Comparable, Codable, Identifiable, CustomStringConvertible {
    let key: String
    var id: String { key }
    var description: String { key }

    init(_ key: String) { self.key = String(key.prefix(10)) }

    init(_ date: Date, calendar: Calendar = .gregorianHere) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        key = Day.write(c.year ?? 2000, c.month ?? 1, c.day ?? 1)
    }

    init(year: Int, month: Int, day: Int) { key = Day.write(year, month, day) }

    init(from decoder: Decoder) throws {
        self.init(try decoder.singleValueContainer().decode(String.self))
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        try box.encode(key)
    }

    private static func write(_ y: Int, _ m: Int, _ d: Int) -> String {
        String(format: "%04d-%02d-%02d", y, m, d)
    }

    static func < (a: Day, b: Day) -> Bool { a.key < b.key }

    /// Noon, which exists on every day of the year. Midnight doesn't
    /// everywhere, on the day the clocks change.
    var noon: Date {
        let n = key.split(separator: "-").compactMap { Int($0) }
        guard n.count == 3 else { return .distantPast }
        return Calendar.gregorianHere.date(
            from: DateComponents(year: n[0], month: n[1], day: n[2], hour: 12)) ?? .distantPast
    }

    var number: Int { Int(key.suffix(2)) ?? 0 }
    var year: Int { Int(key.prefix(4)) ?? 0 }
    var month: Int { Int(key.dropFirst(5).prefix(2)) ?? 0 }

    func adding(_ days: Int) -> Day {
        Day(Calendar.gregorianHere.date(byAdding: .day, value: days, to: noon) ?? noon)
    }

    /// Whole days from this one to `other`; negative when it's earlier.
    func days(to other: Day) -> Int {
        Int((other.noon.timeIntervalSince(noon) / 86_400).rounded())
    }

    func text(_ format: Date.FormatStyle) -> String { noon.formatted(format) }

    /// "Today", "Tomorrow", "Friday", or "Fri, Jan 8" when it's a week off.
    func name(from today: Day) -> String {
        switch today.days(to: self) {
        case 0: "Today"
        case 1: "Tomorrow"
        case 2..<7: text(.dateTime.weekday(.wide))
        default: text(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
    }
}

extension Calendar {
    /// Gregorian whatever the Apple TV's region is set to, because the days
    /// Home Assistant sends are.
    static var gregorianHere: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }
}

enum Stamp {
    /// Reads the ISO 8601 forms the calendar sends: with or without seconds,
    /// fractions and an offset. Foundation's parsers each insist on one exact
    /// form. No offset means local time.
    static func parse(_ text: String) -> Date? {
        guard let m = text.wholeMatch(
            of: #/(\d{4})-(\d\d)-(\d\d)(?:[T ](\d\d):(\d\d)(?::(\d\d)(?:\.\d+)?)?\s*(Z|[+-]\d\d:?\d\d)?)?/#)
        else { return nil }
        var parts = DateComponents(year: Int(m.1), month: Int(m.2), day: Int(m.3),
                                   hour: m.4.flatMap { Int($0) } ?? 0,
                                   minute: m.5.flatMap { Int($0) } ?? 0,
                                   second: m.6.flatMap { Int($0) } ?? 0)
        if let zone = m.7 {
            var seconds = 0
            if zone != "Z" {
                let digits = zone.filter(\.isNumber)
                seconds = ((Int(digits.prefix(2)) ?? 0) * 60 + (Int(digits.suffix(2)) ?? 0)) * 60
                if zone.hasPrefix("-") { seconds = -seconds }
            }
            parts.timeZone = TimeZone(secondsFromGMT: seconds)
        }
        return Calendar.gregorianHere.date(from: parts)
    }
}

extension Date {
    /// "3:30 PM"
    var clock: String { formatted(date: .omitted, time: .shortened) }

    /// "3:30p", "4p": for the small print in a month.
    var shortClock: String {
        let c = Calendar.gregorianHere.dateComponents([.hour, .minute], from: self)
        let h = c.hour ?? 0, m = c.minute ?? 0
        return "\(h % 12 == 0 ? 12 : h % 12)\(m == 0 ? "" : String(format: ":%02d", m))\(h < 12 ? "a" : "p")"
    }

    /// "4 PM", "noon", "midnight"
    var hourName: String {
        switch Calendar.gregorianHere.component(.hour, from: self) {
        case 0: "midnight"
        case 12: "noon"
        default: formatted(.dateTime.hour())
        }
    }
}
