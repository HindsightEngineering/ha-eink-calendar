import Foundation

/// What Home Assistant sends for one page of the calendar: the same answer the
/// iPad page draws (`async_page_data` in coordinator.py).
///
/// Decoding is forgiving. The app and the integration are updated separately,
/// so a field that's missing or new must never leave the TV blank.
struct PageData: Decodable, Equatable {
    var name = ""
    var today = Day(Date())
    var start = Day(Date())
    var weeks = 5
    var showEnd = false
    var unit = "F"
    var calendars: [CalendarInfo] = []
    var events: [CalendarEvent] = []
    var forecast: [Forecast] = []
    var hours: [HourForecast] = []
    var alerts: [WeatherAlert] = []
    var sun: [SunTimes] = []
    var recipe: Recipe?
    var kitchen: Kitchen?
    var problems: [String] = []
    var photos = 0
    var photoSeconds = 20.0
    var idleMinutes = 5.0
    var quiet: [String]?
    var version = ""

    init() {}

    enum CodingKeys: String, CodingKey {
        case name, today, start, weeks, unit, calendars, events, forecast, hours, alerts, sun
        case recipe, kitchen, problems, photos, quiet, version
        case showEnd = "show_end", photoSeconds = "photo_seconds", idleMinutes = "idle_minutes"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        // Without these there is nothing to draw, so here a failure counts.
        today = try c.decode(Day.self, forKey: .today)
        start = try c.decode(Day.self, forKey: .start)
        name = c.get(.name, "")
        weeks = min(8, max(1, c.get(.weeks, 5)))
        showEnd = c.get(.showEnd, false)
        unit = c.get(.unit, "F")
        calendars = c.list(.calendars)
        events = c.list(.events)
        forecast = c.list(.forecast)
        hours = c.list(.hours)
        alerts = c.list(.alerts)
        sun = c.list(.sun)
        recipe = c.maybe(.recipe)
        kitchen = c.maybe(.kitchen)
        problems = c.list(.problems)
        photos = c.get(.photos, 0)
        photoSeconds = max(4, c.get(.photoSeconds, 20))
        idleMinutes = c.get(.idleMinutes, 5)
        quiet = c.maybe(.quiet)
        version = c.get(.version, "")
    }
}

struct CalendarInfo: Decodable, Equatable, Identifiable {
    var id: String
    var name: String
    var color: String
}

struct CalendarEvent: Decodable, Equatable, Hashable, Identifiable {
    struct Leave: Decodable, Equatable, Hashable {
        var at: Date
        var minutes: Int

        enum CodingKeys: String, CodingKey { case at, minutes }
        init(at: Date, minutes: Int) { self.at = at; self.minutes = minutes }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            at = try c.stamp(.at)
            minutes = try c.decode(Int.self, forKey: .minutes)
        }
    }

    var summary: String
    var start: Date
    var end: Date
    var allDay: Bool
    var first: Day
    var last: Day
    /// Drawn as a bar: all day, or longer than a day.
    var bar: Bool
    var calendars: [String]
    /// "trash", "recycle", "green" or "sweep": an icon instead of text.
    var bin: String?
    var location: String
    var details: String
    var leave: Leave?

    var id: String { "\(first.key)|\(start.timeIntervalSince1970)|\(summary)|\(calendars.joined())" }

    enum CodingKeys: String, CodingKey {
        case summary, start, end, first, last, bar, calendars, bin, location, leave
        case allDay = "all_day", details = "description"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        summary = c.get(.summary, "")
        start = try c.stamp(.start)
        end = (try? c.stamp(.end)) ?? start
        allDay = c.get(.allDay, false)
        first = try c.decode(Day.self, forKey: .first)
        last = c.get(.last, first)
        bar = c.get(.bar, allDay)
        calendars = c.list(.calendars)
        bin = c.maybe(.bin)
        location = CalendarEvent.plain(c.get(.location, ""))
        details = CalendarEvent.plain(c.get(.details, ""))
        leave = c.maybe(.leave)
    }

    /// Google descriptions can hold HTML.
    static func plain(_ text: String) -> String {
        text.replacing(#/(?i)<br\s*/?>|</p>|</li>/#, with: "\n")
            .replacing(#/<[^>]+>/#, with: "")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var place: String { location.split(whereSeparator: \.isNewline).first.map(String.init) ?? "" }
    func covers(_ day: Day) -> Bool { first <= day && day <= last }
}

struct Forecast: Decodable, Equatable {
    var day: Day
    var high: Int?
    var low: Int?
    var icon: String?
    var short: String
    var pop: Int?

    enum CodingKeys: String, CodingKey { case day, high, low, icon, short, pop }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = try c.decode(Day.self, forKey: .day)
        high = c.whole(.high)
        low = c.whole(.low)
        icon = c.maybe(.icon)
        short = c.get(.short, "")
        pop = c.whole(.pop)
    }

    var temperatures: String {
        [high, low].compactMap { $0.map { "\($0)°" } }.joined(separator: " / ")
    }
}

struct HourForecast: Decodable, Equatable, Identifiable {
    var at: Date
    var temp: Int
    var icon: String
    var short: String
    var pop: Int
    var wind: Int
    var id: Date { at }

    enum CodingKeys: String, CodingKey { case start, temp, icon, short, pop, wind }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = try c.stamp(.start)
        guard let t = c.whole(.temp) else {
            throw DecodingError.valueNotFound(Int.self, .init(codingPath: c.codingPath, debugDescription: "no temperature"))
        }
        temp = t
        icon = c.get(.icon, "cloudy")
        short = c.get(.short, "")
        pop = c.whole(.pop) ?? 0
        wind = c.whole(.wind) ?? 0
    }
}

struct WeatherAlert: Decodable, Equatable, Identifiable {
    var event: String
    var until: Date?
    var text: String
    var id: String { event + text }

    enum CodingKeys: String, CodingKey { case event, until, text }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        event = try c.decode(String.self, forKey: .event)
        until = try? c.stamp(.until)
        text = c.get(.text, "")
    }
}

struct SunTimes: Decodable, Equatable {
    var day: Day
    var rise: Date
    var set: Date

    enum CodingKeys: String, CodingKey { case day, rise, set }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = try c.decode(Day.self, forKey: .day)
        rise = try c.stamp(.rise)
        set = try c.stamp(.set)
    }

    var daylight: TimeInterval { self.set.timeIntervalSince(rise) }
}

struct Recipe: Decodable, Equatable, Identifiable {
    struct Tip: Decodable, Equatable, Hashable {
        var kind = ""
        var title = ""
        var text = ""
        var temp = ""

        enum CodingKeys: String, CodingKey { case kind, title, text, temp }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            kind = c.get(.kind, "")
            title = c.get(.title, "")
            text = c.get(.text, "")
            temp = c.get(.temp, "")
        }
    }

    var id: String
    var title: String
    var ingredients: [String]
    var steps: [String]
    var text: String
    var note: String
    var pages: Int
    var tips: [Tip]

    enum CodingKeys: String, CodingKey { case id, title, ingredients, steps, text, note, pages, tips }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.get(.id, "")
        title = c.get(.title, "Recipe")
        ingredients = c.list(.ingredients)
        steps = c.list(.steps)
        text = c.get(.text, "")
        note = c.get(.note, "")
        pages = c.get(.pages, 0)
        tips = c.list(.tips)
    }

    var hasWords: Bool { !ingredients.isEmpty || !steps.isEmpty || !text.isEmpty }
}

struct Kitchen: Decodable, Equatable {
    struct Meal: Decodable, Equatable, Identifiable {
        var id: String
        var day: Day
        var at: Date
        var title: String
        var open: Bool

        enum CodingKeys: String, CodingKey { case id, day, at, title, open }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            day = try c.decode(Day.self, forKey: .day)
            at = try c.stamp(.at)
            title = try c.decode(String.self, forKey: .title)
            open = c.get(.open, false)
        }

        var name: String {
            switch Calendar.gregorianHere.component(.hour, from: at) {
            case ..<11: "Breakfast"
            case ..<16: "Lunch"
            default: "Dinner"
            }
        }
    }

    struct Leftover: Decodable, Equatable, Identifiable {
        var id: String
        var title: String
        var made: Day
        var by: Day
    }

    struct Item: Decodable, Equatable, Hashable {
        var name: String
        var recipe: String
    }

    var meals: [Meal] = []
    var leftovers: [Leftover] = []
    var shopping: [Item] = []

    enum CodingKeys: String, CodingKey { case meals, leftovers, shopping }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        meals = c.list(.meals)
        leftovers = c.list(.leftovers)
        shopping = c.list(.shopping)
    }
}

// MARK: - Forgiving decoding

/// Decodes to nil instead of failing, so one odd event can't hide the rest.
private struct Lenient<T: Decodable>: Decodable {
    var value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

extension KeyedDecodingContainer {
    func maybe<T: Decodable>(_ key: Key) -> T? { (try? decodeIfPresent(T.self, forKey: key)) ?? nil }
    func get<T: Decodable>(_ key: Key, _ fallback: T) -> T { maybe(key) ?? fallback }
    func list<T: Decodable>(_ key: Key) -> [T] {
        let all: [Lenient<T>]? = maybe(key)
        return all?.compactMap(\.value) ?? []
    }
    /// Temperatures arrive as 63 or 63.0, depending on the unit.
    func whole(_ key: Key) -> Int? {
        let number: Double? = maybe(key)
        return number.map { Int($0.rounded()) }
    }
    func stamp(_ key: Key) throws -> Date {
        let text = try decode(String.self, forKey: key)
        guard let date = Stamp.parse(text) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "Not a date: \(text)")
        }
        return date
    }
}
