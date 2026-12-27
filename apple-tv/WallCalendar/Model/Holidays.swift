import Foundation

/// The same holidays the iPad page shows. Lunar and religious dates come from
/// Apple's own calendars, so nothing needs updating, except Diwali, which
/// has no calendar here: add its dates after 2030.
struct Holiday: Hashable {
    var name: String
    var emoji: String
    /// Eight nights of Hanukkah are one holiday in the countdown.
    var kind: String
}

enum Holidays {
    private static let diwali: Set<String> = ["2026-11-08", "2027-10-29", "2028-10-17", "2029-11-05", "2030-10-26"]
    @MainActor private static var years: [Int: [Day: [Holiday]]] = [:]

    @MainActor static func on(_ day: Day) -> [Holiday] {
        // Last year's Hanukkah can reach into January.
        [day.year - 1, day.year].flatMap { y -> [Holiday] in
            if years[y] == nil { years[y] = make(y) }
            return years[y]?[day] ?? []
        }
    }

    static func make(_ year: Int) -> [Day: [Holiday]] {
        var out: [Day: [Holiday]] = [:]
        func put(_ day: Day, _ name: String, _ emoji: String, kind: String? = nil) {
            out[day, default: []].append(Holiday(name: name, emoji: emoji, kind: kind ?? name))
        }
        func on(_ m: Int, _ d: Int, _ name: String, _ emoji: String) {
            put(Day(year: year, month: m, day: d), name, emoji)
        }
        /// weekday: 1 is Sunday. n: 3 is the third, -1 the last.
        func nth(_ n: Int, _ weekday: Int, of m: Int, _ name: String, _ emoji: String) {
            let calendar = Calendar.gregorianHere
            let parts = DateComponents(year: year, month: m, hour: 12, weekday: weekday, weekdayOrdinal: n)
            if let date = calendar.date(from: parts) { put(Day(date), name, emoji) }
        }

        on(1, 1, "New Year’s Day", "🎉")
        nth(3, 2, of: 1, "Martin Luther King Jr. Day", "🕊️")
        on(2, 2, "Groundhog Day", "🦫")
        on(2, 14, "Valentine’s Day", "💕")
        nth(3, 2, of: 2, "Presidents’ Day", "🎩")
        on(3, 17, "St. Patrick’s Day", "☘️")
        on(4, 22, "Earth Day", "🌎")
        on(5, 5, "Cinco de Mayo", "🪅")
        nth(2, 1, of: 5, "Mother’s Day", "💐")
        nth(-1, 2, of: 5, "Memorial Day", "🇺🇸")
        on(6, 19, "Juneteenth", "🌟")
        nth(3, 1, of: 6, "Father’s Day", "👔")
        on(7, 4, "Independence Day", "🎆")
        nth(1, 2, of: 9, "Labor Day", "👷")
        on(10, 31, "Halloween", "🎃")
        on(11, 2, "Día de los Muertos", "🌼")
        on(11, 11, "Veterans Day", "🎖️")
        nth(4, 5, of: 11, "Thanksgiving", "🦃")
        on(12, 24, "Christmas Eve", "🧦")
        on(12, 25, "Christmas Day", "🎄")
        on(12, 26, "Kwanzaa begins", "🕯️")
        on(12, 31, "New Year’s Eve", "🥳")

        // Easter, by the usual (Anonymous Gregorian) sum.
        let a = year % 19, b = year / 100, c = year % 100
        let h = (19 * a + b - b / 4 - (b - (b + 8) / 25 + 1) / 3 + 15) % 30
        let l = (32 + 2 * (b % 4) + 2 * (c / 4) - h - c % 4) % 7
        let e = h + l - 7 * ((a + 11 * h + 22 * l) / 451) + 114
        on(e / 31, e % 31 + 1, "Easter", "🐣")

        for key in diwali where key.hasPrefix("\(year)-") { put(Day(key), "Diwali", "🪔") }

        func other(_ id: Calendar.Identifier) -> Calendar {
            var calendar = Calendar(identifier: id)
            // Each of these dates is defined by its own place's day, and noon
            // UTC falls on the right one everywhere we use it.
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            return calendar
        }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let hebrew = other(.hebrew), islamic = other(.islamicUmmAlQura)
        var chinese = other(.chinese)
        chinese.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        guard let first = utc.date(from: DateComponents(year: year, month: 1, day: 1, hour: 12)) else { return out }
        for n in 0..<366 {
            let date = first.addingTimeInterval(Double(n) * 86_400)
            let g = utc.dateComponents([.year, .month, .day], from: date)
            guard g.year == year, let m = g.month, let d = g.day else { break }
            let day = Day(year: year, month: m, day: d)
            let j = hebrew.dateComponents([.month, .day], from: date)
            // Apple numbers Hebrew months from Tishri = 1, always counting Adar I.
            if j.month == 1, j.day == 1 { put(day, "Rosh Hashanah", "🍎") }
            if j.month == 8, j.day == 14 { put(day, "Passover begins", "🍷") }
            if j.month == 3, j.day == 24 {
                for night in 0..<8 {
                    put(day.adding(night), night == 0 ? "First night of Hanukkah" : "Hanukkah, night \(night + 1)", "🕎",
                        kind: "Hanukkah")
                }
            }
            let moon = chinese.dateComponents([.month, .day], from: date)
            if moon.month == 1, moon.day == 1, moon.isLeapMonth != true { put(day, "Lunar New Year", "🧧") }
            let i = islamic.dateComponents([.month, .day], from: date)
            if i.month == 10, i.day == 1 { put(day, "Eid al-Fitr", "🌙") }
        }
        return out
    }
}
