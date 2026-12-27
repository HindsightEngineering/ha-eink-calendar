import SwiftUI

/// The top line of everything that opens over the calendar.
private struct CoverTitle<Buttons: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var buttons: Buttons

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.round(52, .bold)).lineLimit(1).minimumScaleFactor(0.6)
                if let subtitle, !subtitle.isEmpty { Text(subtitle).font(.round(27)).foregroundStyle(Theme.quiet).lineLimit(1) }
            }
            Spacer()
            buttons.font(.round(30, .medium)).buttonStyle(TVButton(isOn: true))
        }
        .focusSection()
    }
}

struct DayView: View {
    @Environment(AppModel.self) private var model
    @State var day: Day

    var body: some View {
        let b = model.briefing(for: day)
        VStack(alignment: .leading, spacing: 26) {
            CoverTitle(title: day.text(.dateTime.weekday(.wide).month(.wide).day()), subtitle: subtitle(b)) {
                Button { day = day.adding(-1) } label: { Image(systemName: "chevron.left").accessibilityLabel("Day before") }
                    .disabled(model.briefing(for: day.adding(-1)) == nil)
                Button { day = day.adding(1) } label: { Image(systemName: "chevron.right").accessibilityLabel("Day after") }
                    .disabled(model.briefing(for: day.adding(1)) == nil)
                Button("Close") { model.cover = nil }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let b {
                        ForEach(b.meals(day)) { MealRow(meal: $0, today: b.today).padding(.leading, 26) }
                        ForEach(b.bins(day), id: \.self) { kind in
                            HStack(spacing: 16) { BinIcon(kind: kind); Text(["recycle": "Recycling", "green": "Yard waste", "sweep": "Street sweeping"][kind] ?? "Trash") }
                                .font(.round(30)).padding(.leading, 38)
                        }
                        let events = b.bars(day) + b.timed(day)
                        ForEach(events) { EventCard(event: $0, day: day) }
                        if events.isEmpty { Text("Nothing on the calendar").font(.round(32)).foregroundStyle(Theme.quiet).padding(.leading, 38) }
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .focusSection()
        }
    }

    private func subtitle(_ b: Briefing?) -> String {
        var parts = Holidays.on(day).map { "\($0.emoji) \($0.name)" }
        if let f = b?.page.forecast.first(where: { $0.day == day }) { parts.append("\(f.short) \(f.temperatures)") }
        if let sun = b?.page.sun.first(where: { $0.day == day }) { parts.append("Sunrise \(sun.rise.clock), sunset \(sun.set.clock)") }
        return parts.joined(separator: "   ")
    }
}

private struct EventCard: View {
    @Environment(AppModel.self) private var model
    var event: CalendarEvent
    var day: Day
    @State private var isOpen = false

    var body: some View {
        // Clicking shows the whole description, when it has a long one.
        Button { isOpen.toggle() } label: {
            HStack(alignment: .top, spacing: 26) {
                Text(Briefing.when(event, on: day)).font(.round(28, .medium)).foregroundStyle(Theme.quiet).frame(width: 330, alignment: .leading)
                Dots(colors: model.color(of: event), size: 24).padding(.top, 7)
                VStack(alignment: .leading, spacing: 4) {
                    Text(event.summary).font(.round(34, .semibold))
                    if !event.location.isEmpty { Text(event.location).font(.round(26)).foregroundStyle(Theme.quiet).lineLimit(isOpen ? nil : 1) }
                    if let leave = event.leave {
                        Label("Leave by \(leave.at.clock), \(leave.minutes) min drive", systemImage: "car.fill").font(.round(26)).foregroundStyle(Theme.sun)
                    }
                    if !event.details.isEmpty { Text(event.details).font(.round(26)).lineLimit(isOpen ? nil : 2) }
                    let names = model.home?.calendars.filter { event.calendars.contains($0.id) }.map(\.name) ?? []
                    Text(names.joined(separator: ", ")).font(.round(24)).foregroundStyle(Theme.quiet)
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 32).padding(.vertical, 16)
        }
        .buttonStyle(.row(20))
    }
}

struct RecipeView: View {
    @Environment(AppModel.self) private var model
    var recipe: Recipe
    /// Sent from Coriander, and so on every screen. Otherwise only here.
    var shared: Bool
    @State private var checked: Set<Int> = []
    @State private var pages: [Int: UIImage] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            CoverTitle(title: recipe.title, subtitle: recipe.note) {
                if shared {
                    Button("Done cooking") { model.doneCooking(recipe, shared: true) }
                    Button("Close") { model.cover = nil }
                } else {
                    Button("Close") { model.doneCooking(recipe, shared: false) }
                }
            }
            if recipe.hasWords { words } else { scans }
        }
    }

    private var words: some View {
        HStack(alignment: .top, spacing: 50) {
            if !recipe.ingredients.isEmpty || !recipe.tips.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(recipe.ingredients.indices, id: \.self) { i in
                            Button { checked.formSymmetricDifference([i]) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 14) {
                                    Image(systemName: checked.contains(i) ? "checkmark.circle.fill" : "circle").foregroundStyle(Theme.leaf)
                                    Text(recipe.ingredients[i]).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }
                                .font(.round(29)).opacity(checked.contains(i) ? 0.45 : 1).padding(.horizontal, 14).padding(.vertical, 7)
                            }
                            .buttonStyle(.row())
                            .accessibilityValue(checked.contains(i) ? "Checked" : "")
                        }
                        ForEach(recipe.tips, id: \.self) { TipRow(tip: $0) }
                    }
                    .padding(6)
                }
                .scrollIndicators(.hidden)
                .frame(width: 640)
                .focusSection()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    let steps = recipe.steps.isEmpty ? recipe.text.components(separatedBy: "\n\n").filter { !$0.isEmpty } : recipe.steps
                    ForEach(steps.indices, id: \.self) { i in
                        // A button only so the remote can reach it: the step
                        // you're on is the highlighted one.
                        Button {} label: {
                            HStack(alignment: .firstTextBaseline, spacing: 22) {
                                if !recipe.steps.isEmpty { Text("\(i + 1)").font(.round(36, .bold)).foregroundStyle(Theme.sun).frame(width: 50, alignment: .trailing) }
                                Text(steps[i]).font(.round(36)).multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(18)
                        }
                        .buttonStyle(.row(20))
                    }
                }
                .padding(6)
            }
            .scrollIndicators(.hidden)
            .focusSection()
        }
    }

    /// A recipe that came as pictures of its pages.
    private var scans: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 40) {
                ForEach(0..<recipe.pages, id: \.self) { page in
                    Button {} label: {
                        if let image = pages[page] {
                            Image(uiImage: image).resizable().scaledToFit().padding(8)
                        } else {
                            ProgressView().frame(width: 600).frame(maxHeight: .infinity)
                        }
                    }
                    .buttonStyle(.row())
                    .accessibilityLabel("Page \(page + 1)")
                    .task { if pages[page] == nil { pages[page] = await model.recipePage(recipe, page) } }
                }
            }
        }
        .focusSection()
    }
}

private struct TipRow: View {
    var tip: Recipe.Tip

    var body: some View {
        Button {} label: {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Image(systemName: ["temp": "thermometer.medium", "safety": "exclamationmark.shield.fill"][tip.kind] ?? "lightbulb.fill")
                    .foregroundStyle(tip.kind == "cook" ? Theme.sun : Theme.coral)
                VStack(alignment: .leading, spacing: 2) {
                    Text([tip.title, tip.temp].filter { !$0.isEmpty }.joined(separator: " ")).font(.round(28, .bold))
                    Text(tip.text).font(.round(25)).foregroundStyle(Color(white: 0.8)).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
        }
        .buttonStyle(.row(16))
    }
}

struct ShoppingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let items = model.home?.kitchen?.shopping ?? []
        VStack(alignment: .leading, spacing: 26) {
            CoverTitle(title: "Shopping list", subtitle: "Check things off in Coriander on your phone") {
                Button("Close") { model.cover = nil }
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 30, alignment: .topLeading), count: 3), spacing: 6) {
                    ForEach(items.indices, id: \.self) { i in
                        Button {} label: {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(items[i].name).font(.round(32, .medium)).lineLimit(1)
                                if !items[i].recipe.isEmpty { Text(items[i].recipe).font(.round(23)).foregroundStyle(Theme.quiet).lineLimit(1) }
                            }
                            .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 8)
                        }
                        .buttonStyle(.row())
                    }
                }
                .padding(6)
            }
            .scrollIndicators(.hidden)
        }
    }
}

struct LeftoverView: View {
    @Environment(AppModel.self) private var model
    var leftover: Kitchen.Leftover

    var body: some View {
        VStack(spacing: 26) {
            Text(leftover.title).font(.round(56, .bold)).multilineTextAlignment(.center)
            if let b = model.briefing { Text(b.age(leftover).text).font(.round(34)).foregroundStyle(Theme.quiet) }
            Text("In the fridge, cooked food keeps 3 to 4 days (USDA).").font(.round(27)).foregroundStyle(Theme.quiet)
            HStack(spacing: 24) {
                Button("All gone") { model.allGone(leftover) }
                Button("Still have some") { model.cover = nil }
            }
            .font(.round(32, .medium)).buttonStyle(TVButton(isOn: true, pad: 34)).padding(.top, 20)
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var isLeaving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            CoverTitle(title: "Settings", subtitle: nil) { Button("Close") { model.cover = nil } }
            HStack(alignment: .top, spacing: 70) {
                column("On the dashboard") {
                    ForEach(Panel.allCases) { panel in
                        check(panel.name, isOn: !model.hiddenPanels.contains(panel.rawValue)) { model.toggle(panel: panel) }
                    }
                }
                column("Calendars") {
                    ForEach(model.home?.calendars ?? []) { calendar in
                        check(calendar.name, color: Color(hex: calendar.color), isOn: !model.hiddenCalendars.contains(calendar.id)) {
                            model.toggle(calendar: calendar.id)
                        }
                    }
                    Text("Only on this TV. Other screens keep their own.").font(.round(24)).foregroundStyle(Theme.quiet).padding(14)
                }
                column("This Apple TV") {
                    if model.slides.hasPictures {
                        row("Start the photo slideshow", "photo.on.rectangle") { model.cover = nil; model.startSlideshow() }
                        Text("Play/Pause on the remote starts it too.").font(.round(24)).foregroundStyle(Theme.quiet).padding(.horizontal, 14)
                    }
                    row(isLeaving ? "Click again to disconnect" : model.isSample ? "Leave the sample calendar" : "Disconnect from Home Assistant",
                        "rectangle.portrait.and.arrow.right") {
                        if isLeaving { model.disconnect() } else { isLeaving = true }
                    }
                    if let version = model.home?.version, !version.isEmpty {
                        Text("Calendar version \(version)").font(.round(24)).foregroundStyle(Theme.quiet).padding(14)
                    }
                }
            }
        }
    }

    private func column(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.round(32, .bold)).padding(.leading, 14).padding(.bottom, 8)
            content()
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
    }

    private func check(_ name: String, color: Color = Theme.leaf, isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle").foregroundStyle(isOn ? color.bright : Theme.quiet)
                Text(name).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.round(30)).padding(.horizontal, 14).padding(.vertical, 11)
        }
        .buttonStyle(.row())
        .accessibilityValue(isOn ? "On" : "Off")
    }

    private func row(_ name: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(name, systemImage: icon).font(.round(30)).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 11)
        }
        .buttonStyle(.row())
    }
}
