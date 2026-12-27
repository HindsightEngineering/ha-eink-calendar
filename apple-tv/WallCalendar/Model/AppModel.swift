import Observation
import SwiftUI
import UIKit

/// Everything on screen comes from here: which page, which view, what's open,
/// and whether the slideshow is running.
@MainActor
@Observable
final class AppModel {
    enum Mode: String, CaseIterable, Identifiable {
        case dashboard = "Dashboard", threeDays = "3 days", week = "Week", month = "Month"
        var id: String { rawValue }
        var days: Int { self == .threeDays ? 3 : 7 }
    }

    enum Cover: Identifiable {
        case day(Day), recipe(Recipe, shared: Bool), shopping, settings, leftover(Kitchen.Leftover)
        var id: String {
            switch self {
            case .day(let d): "day" + d.key
            case .recipe(let r, _): "recipe" + r.id
            case .shopping: "shopping"
            case .settings: "settings"
            case .leftover(let l): "leftover" + l.id
            }
        }
    }

    // MARK: State

    private(set) var source: (any PageSource)?
    private(set) var isSample = false
    /// The current weeks, for the dashboard, reminders and the slideshow.
    private(set) var home: PageData?
    /// Other weeks, by their first day.
    private var pages: [Day: PageData] = [:]
    private(set) var problem: String?
    private(set) var now = Date()

    var mode: Mode = .dashboard { didSet { if mode != oldValue { anchor = nil; defaults.set(mode.rawValue, forKey: "mode") } } }
    /// First day shown when it isn't the current one.
    private(set) var anchor: Day?
    var cover: Cover?

    private(set) var hiddenCalendars: Set<String>
    private(set) var hiddenPanels: Set<String>
    private var dismissedLeaving: Set<String> = []

    private(set) var isSlideshow = false
    private(set) var slides = Slides()

    // MARK: Not shown

    private let defaults = UserDefaults.standard
    @ObservationIgnored private var lastPress = Date()
    @ObservationIgnored private var slideshowSince = Date()
    @ObservationIgnored private var seenRecipe: String?
    @ObservationIgnored private var openedForTests = false
    @ObservationIgnored private var announced: Set<String> = []
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var poller: Task<Void, Never>?

    init() {
        hiddenCalendars = Set(UserDefaults.standard.stringArray(forKey: "hiddenCalendars") ?? [])
        hiddenPanels = Set(UserDefaults.standard.stringArray(forKey: "hiddenPanels") ?? [])
        mode = Mode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .dashboard
        if ProcessInfo.processInfo.arguments.contains("-sample") {
            hiddenCalendars = []; hiddenPanels = []; mode = .dashboard
            useSample()
        } else if ProcessInfo.processInfo.arguments.contains("-empty") {
            // Stay on the setup page, for its test.
        } else if let link = LinkStore.load() {
            source = HomeAssistantSource(link: link)
        }
    }

    // MARK: Connecting

    func connect(_ text: String) async -> String? {
        do {
            let link = try CalendarLink(text)
            let source = HomeAssistantSource(link: link)
            let page = try await source.page(start: nil)
            LinkStore.save(link)
            self.source = source
            isSample = false
            take(page)
            start()
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func useSample() {
        source = SampleSource()
        isSample = true
        problem = nil
        start()
    }

    func disconnect() {
        stop()
        LinkStore.remove()
        source = nil
        home = nil
        pages = [:]
        anchor = nil
        cover = nil
        problem = nil
        seenRecipe = nil
        slides = Slides()
    }

    // MARK: Running

    /// Called when the app comes to the front, and after connecting.
    func start() {
        guard source != nil else { return }
        stop()
        lastPress = Date()
        now = Date()
        poller = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                // Often enough that "Make This Now" feels immediate.
                try? await Task.sleep(for: .seconds(self.isSlideshow ? 15 : 5))
            }
        }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.tick()
            }
        }
    }

    func stop() {
        poller?.cancel()
        ticker?.cancel()
        poller = nil
        ticker = nil
        isSlideshow = false
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func refresh() async {
        guard let source else { return }
        do {
            let page = try await source.page(start: nil)
            guard !Task.isCancelled else { return }
            take(page)
            if let start = pageStart, start != page.start { try await loadPage(start) }
            problem = nil
        } catch is CancellationError {
        } catch {
            // The last good page stays up; the header says it's old.
            if !Task.isCancelled { problem = error.localizedDescription }
        }
        await slides.keepFilled(from: source, wanted: (home?.photos ?? 0) > 0)
        await openForTests()
    }

    /// "-sample -open recipe" starts with the recipe open, for the tests that
    /// take the pictures.
    private func openForTests() async {
        let arguments = ProcessInfo.processInfo.arguments
        guard isSample, !openedForTests, let i = arguments.firstIndex(of: "-open"), i + 1 < arguments.count else { return }
        openedForTests = true
        switch arguments[i + 1] {
        case "recipe": if let recipe = try? await source?.recipe(meal: "") { cover = .recipe(recipe, shared: true) }
        case "shopping": cover = .shopping
        case "settings": cover = .settings
        case "leftover": cover = home?.kitchen?.leftovers.first.map { .leftover($0) }
        case "leaving": home?.events.append(SampleSource.leavingSoon(at: now))
        case "slideshow": startSlideshow()
        default: break
        }
    }

    private func take(_ page: PageData) {
        if page != home, !(openedForTests && home != nil) { home = page }
        let id = page.recipe?.id
        defer { seenRecipe = id ?? "" }
        // Sent from Coriander while this was open: show it. One that was
        // already there when the app started waits behind its button.
        if let recipe = page.recipe, let seenRecipe, seenRecipe != recipe.id {
            wake()
            cover = .recipe(recipe, shared: true)
        } else if page.recipe == nil, case .recipe(_, shared: true) = cover {
            cover = nil         // put away on another screen
        }
    }

    private func tick() {
        // Only the minute shows, so only a new minute redraws anything.
        let time = Date()
        if Int(time.timeIntervalSince1970 / 60) != Int(now.timeIntervalSince1970 / 60) || time < now { now = time }

        for event in leaving where announced.insert(event.id).inserted { wake() }

        guard let briefing else { return }
        let photos = briefing.page.photos > 0 && slides.hasPictures && !briefing.isQuiet
        let idle = time.timeIntervalSince(lastPress)
        if isSlideshow {
            if !photos { isSlideshow = false }
        } else if photos, idle > max(1, briefing.page.idleMinutes) * 60 {
            startSlideshow()
        }
        if !isSlideshow, anchor != nil, idle > 5 * 60 { anchor = nil }   // left on another week

        // While our own slideshow does the job, tvOS shouldn't start its
        // screen saver. But that also keeps the TV on, so after two hours
        // with nobody pressing anything the Apple TV may sleep as usual.
        let stayOn = photos && idle < 2 * 3600
        if UIApplication.shared.isIdleTimerDisabled != stayOn { UIApplication.shared.isIdleTimerDisabled = stayOn }
    }

    // MARK: The remote

    /// Every press comes here first. True means it only woke the screen, and
    /// shouldn't also click whatever is behind the photo.
    func pressed() -> Bool {
        lastPress = Date()
        guard isSlideshow else { return false }
        isSlideshow = false
        return true
    }

    private func wake() {
        lastPress = Date()
        isSlideshow = false
    }

    func startSlideshow() {
        guard slides.hasPictures else { return }
        slideshowSince = Date()
        isSlideshow = true
    }

    // MARK: What's shown

    var briefing: Briefing? {
        home.map { Briefing(page: $0, now: now, hidden: hiddenCalendars) }
    }

    var leaving: [CalendarEvent] { briefing?.leaving(dismissed: dismissedLeaving) ?? [] }
    func dismissLeaving(_ event: CalendarEvent) { dismissedLeaving.insert(event.id) }

    /// The first day on screen. Weeks begin where Home Assistant's do.
    var firstDay: Day {
        guard let home else { return Day(now) }
        if let anchor { return anchor }
        return mode == .threeDays ? home.today : home.start
    }

    /// The page that holds the first day on screen, counted in whole pages
    /// from the current one, so neighboring weeks share a download.
    private var pageStart: Day? {
        guard let home, mode != .dashboard else { return nil }
        return firstDay < home.start || lastDay > home.start.adding(home.weeks * 7 - 1) ? weekStart(firstDay) : home.start
    }

    private var lastDay: Day { firstDay.adding(mode == .month ? (home?.weeks ?? 5) * 7 - 1 : mode.days - 1) }

    private func weekStart(_ day: Day) -> Day {
        guard let home else { return day }
        let n = home.start.days(to: day)
        return home.start.adding(Int((Double(n) / 7).rounded(.down)) * 7)
    }

    /// The events for what's on screen. While other weeks load, that's what
    /// is already known of them, so days that stay on screen don't blink.
    var shown: Briefing? {
        guard let start = pageStart, let home else { return nil }
        if let page = start == home.start ? home : pages[start] { return Briefing(page: page, now: now, hidden: hiddenCalendars) }
        var page = home, known = Set(home.events.map(\.id))
        page.start = start
        for event in pages.values.flatMap(\.events) where known.insert(event.id).inserted { page.events.append(event) }
        return Briefing(page: page, now: now, hidden: hiddenCalendars)
    }

    /// Any page already here that covers a day. The current one is the freshest.
    func briefing(for day: Day) -> Briefing? {
        let all = (home.map { [$0] } ?? []) + pages.values
        return all.first { $0.start <= day && day < $0.start.adding($0.weeks * 7) }
            .map { Briefing(page: $0, now: now, hidden: hiddenCalendars) }
    }

    var isCurrent: Bool { anchor == nil }

    func go(_ pages: Int) {
        let step = mode == .month ? (home?.weeks ?? 5) * 7 - 7 : mode.days   // a month keeps one week in common
        move(days: pages * step)
    }

    func move(days: Int) {
        let target = firstDay.adding(days)
        anchor = target == (mode == .threeDays ? home?.today : home?.start) ? nil : target
        guard let start = pageStart, start != home?.start, pages[start] == nil else { return }
        Task { try? await loadPage(start) }
    }

    func goToday() { anchor = nil }

    private func loadPage(_ start: Day) async throws {
        guard let source else { return }
        let page = try await source.page(start: start)
        if pages.count > 12 { pages = [:] }     // a long browse shouldn't keep a year in memory
        if pages[start] != page { pages[start] = page }
    }

    // MARK: Doing things

    func open(_ meal: Kitchen.Meal) async {
        guard let source, meal.open else { return }
        do {
            cover = .recipe(try await source.recipe(meal: meal.id), shared: false)
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }

    func doneCooking(_ recipe: Recipe, shared: Bool) {
        cover = nil
        guard shared, let source else { return }
        home?.recipe = nil
        Task { try? await source.putAway(recipe: recipe.id) }
    }

    func allGone(_ leftover: Kitchen.Leftover) {
        cover = nil
        home?.kitchen?.leftovers.removeAll { $0.id == leftover.id }
        guard let source else { return }
        Task { try? await source.gone(leftover: leftover.id) }
    }

    func recipePage(_ recipe: Recipe, _ page: Int) async -> UIImage? {
        guard let data = try? await source?.recipePage(recipe.id, page) else { return nil }
        return UIImage(data: data)
    }

    // MARK: Settings

    func toggle(calendar id: String) {
        hiddenCalendars.formSymmetricDifference([id])
        if !isSample { defaults.set(Array(hiddenCalendars), forKey: "hiddenCalendars") }
    }

    func toggle(panel: Panel) {
        hiddenPanels.formSymmetricDifference([panel.rawValue])
        if !isSample { defaults.set(Array(hiddenPanels), forKey: "hiddenPanels") }
    }

    func color(of event: CalendarEvent) -> [Color] { colors(event.calendars) }

    func colors(_ ids: [String]) -> [Color] {
        let found = (home?.calendars ?? []).filter { ids.contains($0.id) }.map { Color(hex: $0.color) }
        return found.isEmpty ? [Color(hex: "#9aa3af")] : found
    }
}

enum Panel: String, CaseIterable, Identifiable {
    case weather, upcoming, meals, shopping, countdown, sky, bins, sweeping, question, photo
    var id: String { rawValue }
    var name: String {
        switch self {
        case .weather: "Weather"
        case .upcoming: "Coming up"
        case .meals: "Meals and leftovers"
        case .shopping: "Shopping list"
        case .countdown: "Counting down"
        case .sky: "Sun and moon"
        case .bins: "Trash and recycling"
        case .sweeping: "Street sweeping"
        case .question: "Question for dinner"
        case .photo: "Photo"
        }
    }
}

/// Photos for the slideshow, two ready ahead of time so none appears late.
@MainActor
@Observable
final class Slides {
    private(set) var current: UIImage?
    @ObservationIgnored private var ready: [UIImage] = []
    @ObservationIgnored private var ids: [String] = []
    @ObservationIgnored private var isFilling = false

    var hasPictures: Bool { current != nil }

    func next() {
        guard !ready.isEmpty else { return }
        current = ready.removeFirst()
    }

    func keepFilled(from source: any PageSource, wanted: Bool) async {
        guard wanted, !isFilling, ready.count < 2 else { return }
        isFilling = true
        defer { isFilling = false }
        let scale = UIScreen.main.scale, size = UIScreen.main.bounds.size
        var misses = 0
        while ready.count < 2, misses < 3 {
            if ids.isEmpty { ids = (try? await source.photoIDs()) ?? [] }
            guard let id = ids.popLast() else { return }
            guard let data = try? await source.photo(id, width: Int(size.width * scale), height: Int(size.height * scale)),
                  let image = await UIImage(data: data)?.byPreparingForDisplay() else { misses += 1; continue }
            if current == nil { current = image } else { ready.append(image) }
        }
    }
}
