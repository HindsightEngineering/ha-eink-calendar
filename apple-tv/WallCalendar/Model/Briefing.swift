import Foundation

/// What the dashboard says, worked out from the page. No views in here, so all
/// of it can be tested. The rules match the iPad page's.
struct Briefing {
    var page: PageData
    var now: Date
    var hidden: Set<String> = []

    var today: Day { page.today }

    /// Events of the calendars that are switched on. Bins always show.
    var events: [CalendarEvent] {
        page.events.filter { $0.bin != nil || $0.calendars.isEmpty || !$0.calendars.allSatisfy(hidden.contains) }
    }

    func timed(_ day: Day) -> [CalendarEvent] {
        events.filter { $0.bin == nil && !$0.bar && $0.covers(day) }.sorted { ($0.start, $0.summary) < ($1.start, $1.summary) }
    }

    func bars(_ day: Day) -> [CalendarEvent] { events.filter { $0.bin == nil && $0.bar && $0.covers(day) } }

    func bins(_ day: Day) -> [String] {
        var seen: [String] = []
        for bin in events.filter({ $0.covers(day) }).compactMap(\.bin) where !seen.contains(bin) { seen.append(bin) }
        return seen
    }

    func meals(_ day: Day) -> [Kitchen.Meal] { page.kitchen?.meals.filter { $0.day == day } ?? [] }

    // MARK: Coming up

    struct Agenda: Identifiable, Equatable {
        struct Row: Identifiable, Equatable {
            var event: CalendarEvent
            var when: String
            var id: String { event.id }
        }
        var day: Day
        var title: String
        var rows: [Row]
        var id: Day { day }
    }

    func agenda(limit: Int = 30) -> [Agenda] {
        var out: [Agenda] = [], count = 0
        let end = page.start.adding(page.weeks * 7 - 1)
        var day = today
        while day <= end, count < limit {
            let bars = events.filter {
                $0.bin == nil && $0.bar && ($0.first == day || (day == today && $0.first < day && $0.last >= day))
            }.map { e -> Agenda.Row in
                let until = e.last.text(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                return .init(event: e, when: e.first == e.last ? "All day" : e.first < day ? "Now until \(until)" : "Until \(until)")
            }
            let timed = timed(day).filter { $0.end > now && ($0.first == day || day == today) }.map {
                Agenda.Row(event: $0, when: Briefing.when($0, on: day))
            }
            if !bars.isEmpty || !timed.isEmpty || day == today {
                out.append(Agenda(day: day, title: day.name(from: today), rows: bars + timed))
                count += bars.count + timed.count
            }
            day = day.adding(1)
        }
        return out
    }

    static func when(_ e: CalendarEvent, on day: Day) -> String {
        if e.allDay { return "All day" }
        if e.first == e.last { return e.end > e.start ? "\(e.start.clock) – \(e.end.clock)" : e.start.clock }
        if day == e.first { return "From \(e.start.clock)" }
        if day == e.last { return "Until \(e.end.clock)" }
        return "All day"
    }

    // MARK: Counting down

    struct Countdown: Identifiable, Equatable {
        var day: Day
        var name: String
        var emoji: String?
        var calendars: [String] = []
        var id: String { day.key + name }
    }

    @MainActor func countdowns() -> [Countdown] {
        var out: [Countdown] = [], kinds: Set<String> = []
        for n in 1...60 where kinds.count < 2 {
            let day = today.adding(n)
            if let h = Holidays.on(day).first(where: { !kinds.contains($0.kind) }) {
                kinds.insert(h.kind)
                out.append(Countdown(day: day, name: h.name, emoji: h.emoji))
            }
        }
        for e in events where e.bin == nil && e.first > today {
            let special = e.summary.contains(
                #/(?i)birthday|party|trip|vacation|visit|concert|wedding|camp|recital|flight/#)
            if special || (e.bar && e.last > e.first), !out.contains(where: { $0.name == e.summary }) {
                out.append(Countdown(day: e.first, name: e.summary, calendars: e.calendars))
            }
        }
        return out.sorted { ($0.day, $0.name) < ($1.day, $1.name) }
    }

    // MARK: Weather

    /// The next 48 hours, with a moon for clear nights.
    var hoursAhead: [HourForecast] {
        page.hours.filter { $0.at.addingTimeInterval(3600) > now }.prefix(48).map { hour in
            var hour = hour
            if isDark(hour.at) { hour.icon = ["sun": "moon", "partly": "mooncloud"][hour.icon] ?? hour.icon }
            return hour
        }
    }

    func isDark(_ date: Date) -> Bool {
        !page.sun.isEmpty && !page.sun.contains { date >= $0.rise && date < $0.set }
    }

    /// The nicest three dry hours in daylight: today's if there still are any.
    var bestTimeOutside: String? {
        let hours = hoursAhead
        func fahrenheit(_ t: Double) -> Double { page.unit == "C" ? t * 9 / 5 + 32 : t }
        for day in [today, today.adding(1)] {
            guard let sun = page.sun.first(where: { $0.day == day }), hours.count >= 3 else { continue }
            var best: (score: Double, from: Date, to: Date, temp: Int)?
            for i in 0...(hours.count - 3) {
                let three = hours[i..<(i + 3)]
                let from = three.first!.at, to = three.last!.at.addingTimeInterval(3600)
                guard Day(from) == day, from >= sun.rise, to <= sun.set else { continue }
                let mean = Double(three.map(\.temp).reduce(0, +)) / 3, t = fahrenheit(mean)
                let pop = three.map(\.pop).max() ?? 0, wind = three.map(\.wind).max() ?? 0
                guard pop < 30, t >= 45, t <= 92, wind <= 25 else { continue }
                let score = abs(t - 70) + Double(pop) * 0.4 + Double(max(0, wind - 10))
                if best == nil || score < best!.score { best = (score, from, to, Int(mean.rounded())) }
            }
            if let best {
                return "\(day.name(from: today)), \(best.from.hourName) to \(best.to.hourName), about \(best.temp)°"
            }
        }
        return nil
    }

    var rain: String? {
        let hours = hoursAhead
        guard hours.count >= 24 else { return nil }
        if let wet = hours.first(where: { $0.pop >= 50 }) {
            if wet.at == hours[0].at { return "Likely now (\(wet.pop)%)" }
            let day = Day(wet.at).name(from: today)
            let name = ["Today": "today", "Tomorrow": "tomorrow"][day] ?? day
            return "Likely from \(name) \(wet.at.hourName) (\(wet.pop)%)"
        }
        let top = hours.map(\.pop).max() ?? 0
        return top < 20 ? "None expected in the next two days" : "Up to a \(top)% chance in the next two days"
    }

    var daylightChange: String? {
        guard let a = page.sun.first(where: { $0.day == today.adding(-1) }),
              let b = page.sun.first(where: { $0.day == today }) else { return nil }
        let minutes = Int(((b.daylight - a.daylight) / 60).rounded())
        return minutes == 0 ? "As much light as yesterday"
            : "\(abs(minutes)) min \(minutes > 0 ? "more" : "less") light than yesterday"
    }

    // MARK: Bins and street sweeping

    struct Notice: Equatable {
        var title: String
        var text: String
        var icons: [String]
    }

    var nextBins: Notice? {
        let bins = page.events.filter { $0.bin != nil && $0.bin != "sweep" && $0.first >= today }.sorted { $0.first < $1.first }
        guard let day = bins.first?.first else { return nil }
        var icons: [String] = []
        for bin in bins where bin.first == day { if let b = bin.bin, !icons.contains(b) { icons.append(b) } }
        let names = icons.map { ["recycle": "recycling", "green": "yard waste"][$0] ?? "trash" }.joined(separator: " and ")
        let title = switch today.days(to: day) {
        case 0: "Bins today"
        case 1: "Bins out tonight"
        default: "Bins \(day.name(from: today))"
        }
        return Notice(title: title, text: names.prefix(1).uppercased() + names.dropFirst(), icons: icons)
    }

    var sweeping: Notice? {
        let next = page.events.filter {
            $0.bin == "sweep" && ($0.allDay ? $0.last >= today : $0.end > now) && today.days(to: $0.first) < 7
        }.min { $0.start < $1.start }
        guard let e = next else { return nil }
        let day = e.first <= today ? "today" : e.first == today.adding(1) ? "tomorrow" : e.first.name(from: today)
        let text = if e.allDay {
            e.first == today.adding(1) ? "Move the car tonight" : "Move the car"
        } else if now >= e.start {
            "No parking until \(e.end.clock)"
        } else {
            "Move the car by \(e.start.clock)"
        }
        return Notice(title: "Street sweeping \(day)", text: text, icons: ["sweep"])
    }

    // MARK: Leaving

    /// From 15 minutes before it's time to go until the event starts.
    func leaving(dismissed: Set<String>) -> [CalendarEvent] {
        events.filter { e in
            guard let leave = e.leave else { return false }
            return now >= leave.at.addingTimeInterval(-15 * 60) && now < e.start && !dismissed.contains(e.id)
        }
    }

    func leaveText(_ e: CalendarEvent) -> String {
        guard let leave = e.leave else { return "" }
        let minutes = Int((leave.at.timeIntervalSince(now) / 60).rounded(.up))
        return minutes > 0 ? "Leave in \(minutes) min for \(e.summary)" : "Time to go to \(e.summary)"
    }

    // MARK: Leftovers

    struct Age: Equatable {
        var text: String
        var isOld: Bool
    }

    func age(_ c: Kitchen.Leftover) -> Age {
        let ago = c.made.days(to: today), left = today.days(to: c.by)
        let made = ago <= 0 ? "today" : ago == 1 ? "yesterday" : c.made.text(.dateTime.weekday(.wide))
        let by = switch left {
        case ..<0: "past 4 days: toss it"
        case 0: "last day to eat it"
        case 1: "eat by tomorrow"
        default: "eat by \(c.by.text(.dateTime.weekday(.wide)))"
        }
        return Age(text: "Made \(made), \(by)", isOld: left < 0)
    }

    // MARK: Quiet hours and dinner

    /// Home Assistant's quiet hours, such as 22:00 to 06:00.
    var isQuiet: Bool {
        guard let quiet = page.quiet, quiet.count == 2 else { return false }
        let c = Calendar.gregorianHere.dateComponents([.hour, .minute], from: now)
        let time = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        return quiet[0] <= quiet[1] ? time >= quiet[0] && time < quiet[1] : time >= quiet[0] || time < quiet[1]
    }

    var question: String {
        let n = Day("2026-01-01").days(to: today) % Self.questions.count
        return Self.questions[(n + Self.questions.count) % Self.questions.count]
    }

    /// The same list, in the same order, as the iPad page, so every screen asks the same thing.
    static let questions: [String] = [
        "What made you laugh today?",
        "If our family had a flag, what would be on it?",
        "What was the best thing you ate this week?",
        "If you could talk to one animal, which one?",
        "What is something kind you saw today?",
        "Where should our next adventure be?",
        "What song is stuck in your head?",
        "What would you build with a mountain of cardboard?",
        "What is your favorite sound?",
        "If today were a color, which one would it be?",
        "What is one thing you learned this week?",
        "What superpower would help you most today?",
        "Who would you like to call this week?",
        "What is the best smell in the world?",
        "What would you name a pet dragon?",
        "What are you looking forward to?",
        "What was hard today, and what helped?",
        "What should we cook together next?",
        "If you were tiny, where in the house would you live?",
        "What makes a good friend?",
        "What is your favorite thing about this time of year?",
        "What would you put in a time capsule?",
        "What made you feel proud lately?",
        "If our car could talk, what would it say?",
        "What is the silliest dance move you know?",
        "Which story could you hear again and again?",
        "What do clouds feel like?",
        "What would you do with one extra hour a day?",
        "What is something you want to try?",
        "Who helped you today?",
        "What is a small thing that makes you happy?",
    ]
}

// MARK: - Bars across a week

/// Where a long event sits in one week of the month view.
struct BarSegment: Identifiable, Equatable {
    var event: CalendarEvent
    var from: Int
    var to: Int
    var lane: Int
    var startsHere: Bool
    var endsHere: Bool
    var id: String { event.id }

    static func lay(_ events: [CalendarEvent], from first: Day) -> [BarSegment] {
        let last = first.adding(6)
        var ends: [Int] = []
        return events.filter { $0.bin == nil && $0.bar && $0.last >= first && $0.first <= last }
            .map { (e: $0, a: max(0, first.days(to: $0.first)), b: min(6, first.days(to: $0.last))) }
            .sorted { ($0.a, -($0.b - $0.a), $0.e.summary) < ($1.a, -($1.b - $1.a), $1.e.summary) }
            .map { e, a, b in
                let lane = ends.firstIndex { $0 < a } ?? ends.count
                if lane == ends.count { ends.append(b) } else { ends[lane] = b }
                return BarSegment(event: e, from: a, to: b, lane: lane, startsHere: e.first >= first, endsHere: e.last <= last)
            }
    }
}
