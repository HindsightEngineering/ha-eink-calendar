import Foundation
import Testing
import UIKit
@testable import WallCalendar

@Suite struct DayTests {
    @Test func countsAcrossDaylightSaving() {
        #expect(Day("2026-03-07").adding(1) == Day("2026-03-08"))
        #expect(Day("2026-03-07").days(to: Day("2026-03-10")) == 3)
        #expect(Day("2026-12-27").days(to: Day("2026-12-20")) == -7)
        #expect(Day("2026-12-31").adding(1).key == "2027-01-01")
    }

    @Test func readsEveryStampTheCalendarSends() {
        let noon = Date(timeIntervalSince1970: 1_798_401_600)     // 2026-12-27 20:00 UTC
        #expect(Stamp.parse("2026-12-27T20:00:00Z") == noon)
        #expect(Stamp.parse("2026-12-27T20:00:00.123456Z") == noon)
        #expect(Stamp.parse("2026-12-27T12:00:00-08:00") == noon)
        #expect(Stamp.parse("2026-12-27T12:00-08:00") == noon)
        #expect(Stamp.parse("2026-12-28T01:30:00+0530") == noon)
        #expect(Stamp.parse("2026-12-27").map { Day($0) } == Day("2026-12-27"))
        #expect(Stamp.parse("soon") == nil)
    }
}

@Suite struct HolidayTests {
    private func find(_ name: String, _ year: Int) -> [String] {
        Holidays.make(year).filter { $0.value.contains { $0.name == name } }.map(\.key.key).sorted()
    }

    @Test func movableDates() {
        #expect(find("Easter", 2026) == ["2026-04-05"])
        #expect(find("Easter", 2027) == ["2027-03-28"])
        #expect(find("Easter", 2028) == ["2028-04-16"])
        #expect(find("Thanksgiving", 2026) == ["2026-11-26"])
        #expect(find("Memorial Day", 2027) == ["2027-05-31"])
        #expect(find("Mother’s Day", 2027) == ["2027-05-09"])
        #expect(find("Diwali", 2027) == ["2027-10-29"])
    }

    @Test func otherCalendars() {
        #expect(find("Rosh Hashanah", 2026) == ["2026-09-12"])
        #expect(find("Rosh Hashanah", 2027) == ["2027-10-02"])
        #expect(find("Passover begins", 2027) == ["2027-04-21"])
        #expect(find("First night of Hanukkah", 2026) == ["2026-12-04"])
        #expect(find("First night of Hanukkah", 2027) == ["2027-12-24"])
        #expect(find("Lunar New Year", 2026) == ["2026-02-17"])
        #expect(find("Lunar New Year", 2027) == ["2027-02-06"])
        #expect(find("Lunar New Year", 2028) == ["2028-01-26"])
        #expect(find("Lunar New Year", 2030) == ["2030-02-03"])
        #expect(find("Eid al-Fitr", 2027) == ["2027-03-09"])
    }

    @Test @MainActor func hanukkahRunsIntoJanuary() {
        // 2027's eight nights start on December 24 and end on the 31st;
        // 2024's reached January 1, 2025.
        #expect(Holidays.on(Day("2025-01-01")).map(\.kind).contains("Hanukkah"))
    }
}

@Suite struct MoonTests {
    @Test func knownPhases() {
        // Full moon 2026-12-24 01:28 UTC; new moon 2027-01-07 20:24 UTC.
        let moon = Moon(at: Stamp.parse("2026-12-20T12:00:00Z")!)
        #expect(abs(moon.nextFull.timeIntervalSince(Stamp.parse("2026-12-24T01:28:00Z")!)) < 900)
        #expect(moon.name == "Waxing gibbous")
        #expect(Moon(at: Stamp.parse("2027-01-07T20:30:00Z")!).name == "New moon")
    }
}

@Suite struct LinkTests {
    @Test func readsTheLink() throws {
        let link = try CalendarLink("`http://192.168.0.182/eink_calendar/kitchen_calendar?token=ab-C_1&view=touch`\n")
        #expect(link.base.absoluteString == "http://192.168.0.182")
        #expect(link.device == "kitchen_calendar")
        #expect(link.token == "ab-C_1")
        #expect(try CalendarLink(link.text) == link)
        #expect(try CalendarLink("192.168.0.182:8123/eink_calendar/k?token=x").base.port == 8123)
    }

    @Test func saysWhatIsWrong() {
        #expect(throws: CalendarLink.Problem.noToken) { try CalendarLink("http://192.168.0.182/eink_calendar/k") }
        #expect(throws: CalendarLink.Problem.wrongPage) { try CalendarLink("http://192.168.0.182/lovelace/0") }
        #expect(throws: CalendarLink.Problem.notALink) { try CalendarLink("hello") }
    }
}

@MainActor @Suite struct BriefingTests {
    private let today = Day("2026-12-27")
    private func page() throws -> PageData { try SampleSource.load(today: today) }
    private func at(_ time: String) -> Date { Stamp.parse("2026-12-27T\(time)")! }

    private func event(_ name: String, _ start: String, _ end: String, allDay: Bool = false, bar: Bool? = nil, extra: String = "") throws -> CalendarEvent {
        let last = allDay ? Day(end).adding(-1).key : String(end.prefix(10))
        return try JSONDecoder().decode(CalendarEvent.self, from: Data("""
        {"summary":"\(name)","start":"\(start)","end":"\(end)","all_day":\(allDay),"first":"\(start.prefix(10))",
         "last":"\(last)","bar":\(bar ?? allDay),"calendars":["a"]\(extra)}
        """.utf8))
    }

    @Test func sampleLoadsWhole() throws {
        let page = try page()
        #expect(page.today == today)
        #expect(page.events.count > 10)
        #expect(page.hours.count > 24)
        #expect(!page.calendars.isEmpty)
        #expect(page.kitchen?.meals.isEmpty == false)
        // Moved to another week, everything moves along.
        let later = try SampleSource.load(today: Day("2027-03-02"))
        #expect(later.events.count == page.events.count)
        #expect(later.events[0].first == page.events[0].first.adding(today.days(to: Day("2027-03-02"))))
    }

    @Test func oddDataDoesNotHideTheRest() throws {
        let json = """
        {"today":"2026-12-27","start":"2026-12-27","weeks":"many","unit":null,"new_thing":[1],
         "events":[{"summary":"No dates"},{"summary":"Fine","start":"2026-12-27T10:00-08:00","end":"2026-12-27T11:00-08:00","first":"2026-12-27","last":"2026-12-27"}],
         "hours":[{"start":"2026-12-27T10:00-08:00","temp":61.6}]}
        """
        let page = try JSONDecoder().decode(PageData.self, from: Data(json.utf8))
        #expect(page.events.map(\.summary) == ["Fine"])
        #expect(page.weeks == 5)
        #expect(page.unit == "F")
        #expect(page.hours.first?.temp == 62)
    }

    @Test func agendaSkipsWhatIsOver() throws {
        var page = try page()
        page.events = [try event("Breakfast", "2026-12-27T08:00", "2026-12-27T09:00"),
                       try event("Party", "2026-12-27T18:00", "2026-12-27T20:00"),
                       try event("Trip", "2026-12-26", "2026-12-30", allDay: true),
                       try event("Dentist", "2026-12-29T10:00", "2026-12-29T11:00")]
        let agenda = Briefing(page: page, now: at("12:00")).agenda()
        #expect(agenda.map(\.title) == ["Today", "Tuesday"])
        #expect(agenda[0].rows.map(\.event.summary) == ["Trip", "Party"])
        #expect(agenda[0].rows[0].when.hasPrefix("Now until"))
        // Switched off, a calendar's events are gone, but bins stay.
        #expect(Briefing(page: page, now: at("12:00"), hidden: ["a"]).agenda().flatMap(\.rows).isEmpty)
    }

    @Test func leaving() throws {
        var page = try page()
        page.events = [try event("Game", "2026-12-27T15:00", "2026-12-27T16:00", extra: #","leave":{"at":"2026-12-27T14:30","minutes":25}"#)]
        #expect(Briefing(page: page, now: at("14:10")).leaving(dismissed: []).isEmpty)
        let soon = Briefing(page: page, now: at("14:20"))
        #expect(soon.leaving(dismissed: []).count == 1)
        #expect(soon.leaveText(page.events[0]) == "Leave in 10 min for Game")
        #expect(soon.leaving(dismissed: [page.events[0].id]).isEmpty)
        #expect(Briefing(page: page, now: at("14:40")).leaveText(page.events[0]) == "Time to go to Game")
        #expect(Briefing(page: page, now: at("15:00")).leaving(dismissed: []).isEmpty)
    }

    @Test func quietHoursCrossMidnight() throws {
        var page = try page()
        page.quiet = ["22:00", "06:00"]
        #expect(Briefing(page: page, now: at("23:30")).isQuiet)
        #expect(Briefing(page: page, now: at("05:59")).isQuiet)
        #expect(!Briefing(page: page, now: at("06:00")).isQuiet)
        page.quiet = nil
        #expect(!Briefing(page: page, now: at("23:30")).isQuiet)
    }

    @Test func leftoversAge() throws {
        let b = Briefing(page: try page(), now: at("12:00"))
        let old = Kitchen.Leftover(id: "1", title: "Soup", made: Day("2026-12-22"), by: Day("2026-12-26"))
        #expect(b.age(old).isOld)
        #expect(b.age(old).text == "Made Tuesday, past 4 days: toss it")
        let new = Kitchen.Leftover(id: "2", title: "Soup", made: Day("2026-12-26"), by: Day("2026-12-28"))
        #expect(b.age(new).text == "Made yesterday, eat by tomorrow")
    }

    @Test func countdownsAreInOrder() throws {
        let all = Briefing(page: try page(), now: at("12:00")).countdowns()
        #expect(all.first?.name == "New Year’s Eve")
        #expect(all.map(\.day) == all.map(\.day).sorted())
    }

    @Test func barsShareLanes() throws {
        let events = [try event("Long", "2026-12-26", "2026-12-30", allDay: true),
                      try event("Early", "2026-12-28", "2026-12-29", allDay: true),
                      try event("After", "2026-12-30", "2027-01-05", allDay: true)]
        let bars = BarSegment.lay(events, from: today)
        #expect(bars.map(\.event.summary) == ["Long", "Early", "After"])
        #expect(bars.map(\.lane) == [0, 1, 0])
        #expect(!bars[0].startsHere && bars[0].endsHere)
        #expect(bars[2].to == 6 && !bars[2].endsHere)
    }

    @Test func plainText() {
        #expect(CalendarEvent.plain("Bring <b>snacks</b><br>Tom &amp; Jo") == "Bring snacks\nTom & Jo")
    }
}

/// Against TestServer/server.py, at the addresses the workflow passes in: this
/// computer's own, and its address on the network, because Apple's rules for
/// plain http differ between the two.
@Suite(.enabled(if: !ConnectionTests.links.isEmpty)) struct ConnectionTests {
    static let links = (ProcessInfo.processInfo.environment["CALENDAR_LINKS"] ?? "").split(separator: ",").map(String.init)

    @Test(arguments: links) func reads(_ text: String) async throws {
        let source = HomeAssistantSource(link: try CalendarLink(text))
        let page = try await source.page(start: Day("2026-12-27"))
        #expect(page.name == "Kitchen Calendar")
        #expect(page.events.count == 43)
        #expect(page.hours.count == 72 && page.forecast.count == 7 && page.sun.count == 4)
        #expect(page.events.contains { $0.leave != nil })
        #expect(page.kitchen?.shopping.count == 16)
        let recipe = try await source.recipe(meal: "p1")
        #expect(recipe.title == "Honey Garlic Chicken" && recipe.steps.count == 3 && !recipe.tips.isEmpty)
        let ids = try await source.photoIDs()
        #expect(ids.count == 6)
        #expect(UIImage(data: try await source.photo(ids[0], width: 1920, height: 1080)) != nil)
        try await source.gone(leftover: "c12026-12-27T18:33:20Z")
        try await source.putAway(recipe: recipe.id)
    }

    @Test func saysWhatWentWrong() async throws {
        let wrong = Self.links[0].replacingOccurrences(of: "test-token", with: "old-token")
        await #expect(throws: SourceError.refused) { try await HomeAssistantSource(link: CalendarLink(wrong)).page(start: nil) }
        await #expect(throws: SourceError.noRecipe) { try await HomeAssistantSource(link: CalendarLink(Self.links[0])).recipe(meal: "none") }
        let nobody = try CalendarLink("http://127.0.0.1:9/eink_calendar/k?token=x")
        await #expect(throws: SourceError.unreachable) { try await HomeAssistantSource(link: nobody).page(start: nil) }
    }

    @Test func keepsTheLink() throws {
        let link = try CalendarLink(Self.links[0])
        #expect(LinkStore.save(link))
        #expect(LinkStore.load() == link)
        LinkStore.remove()
        #expect(LinkStore.load() == nil)
    }
}
