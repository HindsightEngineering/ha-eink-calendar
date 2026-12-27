import Charts
import SwiftUI

struct DashboardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let b = model.briefing {
            HStack(alignment: .top, spacing: 56) {
                // Two days of weather, then what's next, then the kitchen. A
                // column with everything switched off gives its room away.
                if shows(.weather) || shows(.sky) || shows(.bins) || shows(.sweeping) {
                    VStack(alignment: .leading, spacing: 26) {
                        if shows(.weather) { WeatherPanel(b: b) }
                        if shows(.bins), let bins = b.nextBins { NoticeRow(notice: bins) }
                        if shows(.sweeping), let sweeping = b.sweeping { NoticeRow(notice: sweeping) }
                        if shows(.sky) { SkyPanel(b: b) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                if shows(.upcoming) || shows(.question) {
                    VStack(alignment: .leading, spacing: 26) {
                        if shows(.upcoming) { UpcomingPanel(b: b) }
                        if shows(.question) {
                            PanelBox(title: "Question for dinner", color: Theme.grape) {
                                Text(b.question).font(.round(28)).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                if hasKitchen(b) || shows(.countdown) || showsPhoto {
                    VStack(alignment: .leading, spacing: 26) {
                        if let kitchen = b.page.kitchen {
                            if shows(.meals), !kitchen.meals.isEmpty || !kitchen.leftovers.isEmpty {
                                MealsPanel(b: b, kitchen: kitchen)
                            }
                            if shows(.shopping), !kitchen.shopping.isEmpty { ShoppingPanel(items: kitchen.shopping) }
                        }
                        if shows(.countdown) { CountdownPanel(b: b).layoutPriority(1) }
                        if showsPhoto, let photo = model.slides.current {
                            Color.clear.overlay { Image(uiImage: photo).resizable().scaledToFill() }
                                .clipShape(.rect(cornerRadius: 20)).frame(minHeight: 150)
                                .accessibilityLabel("Photo")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
    }

    private func shows(_ panel: Panel) -> Bool { !model.hiddenPanels.contains(panel.rawValue) }
    private var showsPhoto: Bool { shows(.photo) && model.slides.hasPictures }
    private func hasKitchen(_ b: Briefing) -> Bool {
        guard let k = b.page.kitchen else { return false }
        return (shows(.meals) && !(k.meals.isEmpty && k.leftovers.isEmpty)) || (shows(.shopping) && !k.shopping.isEmpty)
    }
}

struct PanelBox<Content: View>: View {
    var title: String
    var color: Color
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.round(30, .bold)).foregroundStyle(color)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct WeatherPanel: View {
    var b: Briefing

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(b.page.alerts.prefix(2)) { alert in
                Label {
                    Text(alert.event + (alert.until.map { " until \(Day($0) == b.today ? $0.clock : Day($0).name(from: b.today) + " " + $0.clock)" } ?? ""))
                        .font(.round(26, .semibold)).lineLimit(2)
                } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                .foregroundStyle(Theme.coral)
            }
            let hours = b.hoursAhead
            if let now = hours.first {
                HStack(spacing: 22) {
                    WeatherIcon(name: now.icon).font(.system(size: 76))
                    Text("\(now.temp)°").font(.round(96, .semibold)).fixedSize()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(now.short).font(.round(28, .medium)).lineLimit(2).minimumScaleFactor(0.8)
                        if now.wind > 0 { Text("Wind \(now.wind) \(b.page.unit == "C" ? "km/h" : "mph")").font(.round(24)).foregroundStyle(Theme.quiet) }
                    }
                }
            }
            ForEach(b.page.forecast.filter { $0.day >= b.today }.prefix(2), id: \.day) { day in
                HStack(spacing: 14) {
                    Text(day.day.name(from: b.today)).font(.round(28, .semibold)).frame(width: 150, alignment: .leading)
                    WeatherIcon(name: day.icon).font(.system(size: 30)).frame(width: 46)
                    Text(day.temperatures).font(.round(28, .medium)).fixedSize()
                    Text(day.short).font(.round(24)).foregroundStyle(Theme.quiet).lineLimit(1)
                }
            }
            if hours.count > 6 { HourChart(hours: hours, unit: b.page.unit) }
            VStack(alignment: .leading, spacing: 6) {
                if let rain = b.rain { fact("umbrella.fill", Theme.sky, "Rain", rain) }
                if let best = b.bestTimeOutside { fact("figure.walk", Theme.leaf, "Best time outside", best) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func fact(_ icon: String, _ color: Color, _ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 34)
            Text("\(Text(title).fontWeight(.semibold)): \(text)").fixedSize(horizontal: false, vertical: true)
        }
        .font(.round(25))
    }
}

private struct HourChart: View {
    var hours: [HourForecast]
    var unit: String

    var body: some View {
        let low = Double(hours.map(\.temp).min() ?? 0), high = Double(hours.map(\.temp).max() ?? 0)
        let floor = low - max(4, (high - low) * 0.5)
        Chart {
            ForEach(hours) { hour in
                // Rain rises from the bottom, as a share of the chart's height.
                AreaMark(x: .value("Time", hour.at), yStart: .value("Rain", floor),
                         yEnd: .value("Rain", floor + (high - floor) * Double(hour.pop) / 100), series: .value("What", "rain"))
                    .foregroundStyle(Theme.sky.opacity(0.35))
                LineMark(x: .value("Time", hour.at), y: .value("Temperature", hour.temp), series: .value("What", "temp"))
                    .foregroundStyle(Theme.sun).lineStyle(StrokeStyle(lineWidth: 5, lineCap: .round))
                    .interpolationMethod(.monotone)
            }
            ForEach([hours.max { $0.temp < $1.temp }, hours.min { $0.temp < $1.temp }].compactMap { $0 }) { hour in
                PointMark(x: .value("Time", hour.at), y: .value("Temperature", hour.temp)).foregroundStyle(Theme.sun).symbolSize(110)
                    .annotation(position: Double(hour.temp) == high ? .top : .bottom, spacing: 4) {
                        Text("\(hour.temp)°").font(.round(22, .semibold))
                    }
            }
        }
        .chartYScale(domain: floor...(high + max(3, (high - low) * 0.35)))
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 12)) { value in
                AxisGridLine().foregroundStyle(Theme.line)
                AxisValueLabel(anchor: .top) {
                    if let date = value.as(Date.self) {
                        Text(Calendar.gregorianHere.component(.hour, from: date) == 0
                             ? date.formatted(.dateTime.weekday(.abbreviated)) : date.hourName)
                            .font(.round(22)).foregroundStyle(Theme.quiet)
                    }
                }
            }
        }
        .frame(minHeight: 130, maxHeight: 210)
        .accessibilityLabel("Temperature for the next two days, from \(Int(low))° to \(Int(high))°")
    }
}

private struct NoticeRow: View {
    var notice: Briefing.Notice

    var body: some View {
        HStack(spacing: 18) {
            HStack(spacing: 8) { ForEach(notice.icons, id: \.self) { BinIcon(kind: $0) } }.font(.round(36))
            VStack(alignment: .leading, spacing: 0) {
                Text(notice.title).font(.round(28, .semibold))
                Text(notice.text).font(.round(24)).foregroundStyle(Theme.quiet)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SkyPanel: View {
    var b: Briefing

    var body: some View {
        let moon = Moon(at: b.now)
        HStack(spacing: 20) {
            MoonPicture(phase: moon.phase).frame(width: 58, height: 58)
            VStack(alignment: .leading, spacing: 0) {
                if let sun = b.page.sun.first(where: { $0.day == b.today }) {
                    Text("Sunrise \(sun.rise.clock), sunset \(sun.set.clock)").font(.round(26, .medium))
                }
                Text([b.daylightChange, "\(moon.name), full \(fullMoon(moon))"].compactMap { $0 }.joined(separator: ". "))
                    .font(.round(24)).foregroundStyle(Theme.quiet).lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func fullMoon(_ moon: Moon) -> String {
        let name = Day(moon.nextFull).name(from: b.today)
        return name == "Today" ? "tonight" : name == "Tomorrow" ? "tomorrow" : name
    }
}

struct MoonPicture: View {
    var phase: Double

    var body: some View {
        Canvas { context, size in
            let r = min(size.width, size.height) / 2, c = CGPoint(x: size.width / 2, y: size.height / 2)
            let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            context.fill(disc, with: .color(Color(white: 0.2)))
            // The lit half circle, plus or minus the ellipse where day meets night.
            var lit = Path()
            let waxing = phase < 0.5, squash = cos(2 * .pi * phase)
            for i in 0...40 {
                let a = -Double.pi / 2 + .pi * Double(i) / 40
                let p = CGPoint(x: c.x + (waxing ? 1 : -1) * r * cos(a), y: c.y + r * sin(a))
                if i == 0 { lit.move(to: p) } else { lit.addLine(to: p) }
            }
            for i in 0...40 {
                let a = Double.pi / 2 - .pi * Double(i) / 40
                lit.addLine(to: CGPoint(x: c.x + (waxing ? 1 : -1) * squash * r * cos(a), y: c.y + r * sin(a)))
            }
            context.fill(lit, with: .color(Color(hex: "#fff3c9")))
        }
    }
}

private struct UpcomingPanel: View {
    @Environment(AppModel.self) private var model
    var b: Briefing

    var body: some View {
        PanelBox(title: "Coming up", color: Theme.coral) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(b.agenda()) { group in
                        HStack {
                            Text(group.title).font(.round(27, .semibold))
                            ForEach(Holidays.on(group.day), id: \.self) { Text("\($0.emoji) \($0.name)").font(.round(24)) }
                                .foregroundStyle(Theme.quiet)
                        }
                        .padding(.top, group.day == b.today ? 0 : 14)
                        if group.rows.isEmpty {
                            Button { model.cover = .day(group.day) } label: {
                                Text("Nothing else today").font(.round(27)).foregroundStyle(Theme.quiet)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            }
                            .buttonStyle(.row())
                        }
                        ForEach(group.rows) { row in
                            Button { model.cover = .day(group.day) } label: { label(row) }.buttonStyle(.row())
                        }
                    }
                }
                .padding(4)
            }
            .scrollIndicators(.hidden)
            .padding(-4)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .focusSection()
    }

    private func label(_ row: Briefing.Agenda.Row) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Dots(colors: model.color(of: row.event), size: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(row.event.summary).font(.round(29, .medium)).lineLimit(1)
                Text([row.when, row.event.place].filter { !$0.isEmpty }.joined(separator: ", "))
                    .font(.round(23)).foregroundStyle(Theme.quiet).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 6)
    }
}

struct MealsPanel: View {
    @Environment(AppModel.self) private var model
    var b: Briefing
    var kitchen: Kitchen

    var body: some View {
        PanelBox(title: "Meals and leftovers", color: Theme.leaf) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(kitchen.meals.filter { $0.day >= b.today }.prefix(3)) { MealRow(meal: $0, today: b.today) }
                ForEach(kitchen.leftovers.prefix(3)) { leftover in
                    let age = b.age(leftover)
                    Button { model.cover = .leftover(leftover) } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(leftover.title).font(.round(28, .medium)).lineLimit(1)
                            Text(age.text).font(.round(23)).foregroundStyle(age.isOld ? Theme.coral : Theme.quiet).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 5)
                    }
                    .buttonStyle(.row())
                }
            }
            .padding(.horizontal, -12)
        }
        .focusSection()
    }
}

struct MealRow: View {
    @Environment(AppModel.self) private var model
    var meal: Kitchen.Meal
    var today: Day

    var body: some View {
        // Always focusable, so moving down the list never skips a row. Only
        // a meal that has a recipe opens one.
        Button { if meal.open { Task { await model.open(meal) } } else { model.cover = .day(meal.day) } } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(meal.title).font(.round(28, .medium)).lineLimit(1)
                Text(meal.day == today && meal.name == "Dinner" ? "Tonight"
                     : "\(meal.day.name(from: today)), \(meal.name.lowercased())")
                    .font(.round(23)).foregroundStyle(Theme.quiet)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 5)
        }
        .buttonStyle(.row())
    }
}

private struct ShoppingPanel: View {
    @Environment(AppModel.self) private var model
    var items: [Kitchen.Item]

    var body: some View {
        Button { model.cover = .shopping } label: {
            PanelBox(title: "Shopping list, \(items.count) \(items.count == 1 ? "item" : "items")", color: Theme.sun) {
                Text(items.prefix(12).map(\.name).joined(separator: ", ") + (items.count > 12 ? ", …" : ""))
                    .font(.round(26)).lineLimit(3).multilineTextAlignment(.leading)
            }
            .padding(12)
        }
        .buttonStyle(.row(18))
        .padding(-12)
        .focusSection()
    }
}

private struct CountdownPanel: View {
    @Environment(AppModel.self) private var model
    var b: Briefing

    var body: some View {
        let all = b.countdowns()
        if !all.isEmpty {
            PanelBox(title: "Counting down", color: Theme.rose) {
                Fitting(items: all, spacing: 8, most: 5) { item in
                    let days = b.today.days(to: item.day)
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text("\(days)").font(.round(36, .bold)).monospacedDigit().frame(width: 52, alignment: .trailing)
                        Text(days == 1 ? "day" : "days").font(.round(24)).foregroundStyle(Theme.quiet).frame(width: 60, alignment: .leading)
                        if let emoji = item.emoji { Text(emoji).font(.round(28)) } else { Dots(colors: model.colors(item.calendars), size: 18) }
                        Text(item.name).font(.round(27, .medium)).lineLimit(1)
                    }
                }
            }
        }
    }
}
