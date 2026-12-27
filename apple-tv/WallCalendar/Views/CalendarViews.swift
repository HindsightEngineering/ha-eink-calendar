import SwiftUI

/// Weeks in rows. The cells are counted by position, not by date, so the
/// highlight stays put when the page moves to other weeks.
struct MonthView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Int?
    @State private var settled: Int?

    static let lane: CGFloat = 30
    static let top: CGFloat = 40

    var body: some View {
        let weeks = model.home?.weeks ?? 5, first = model.firstDay, b = model.shown
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    Text(first.adding(i).text(.dateTime.weekday(.wide)))
                        .font(.round(24, .semibold)).foregroundStyle(Theme.quiet).frame(maxWidth: .infinity)
                }
            }
            GeometryReader { space in
                let height = (space.size.height - CGFloat(weeks - 1) * 6) / CGFloat(weeks)
                let width = (space.size.width - 36) / 7
                VStack(spacing: 6) {
                    ForEach(0..<weeks, id: \.self) { w in
                        let start = first.adding(w * 7)
                        let bars = BarSegment.lay(b?.events ?? [], from: start)
                        let room = max(0, Int((height - Self.top - 4) / Self.lane))
                        ZStack(alignment: .topLeading) {
                            HStack(spacing: 6) {
                                ForEach(0..<7, id: \.self) { i in
                                    MonthCell(day: start.adding(i), b: b, bars: bars.filter { $0.from <= i && i <= $0.to }, room: room)
                                        .frame(width: width, height: height)
                                        .focused($focused, equals: w * 7 + i)
                                }
                            }
                            ForEach(bars.filter { $0.lane < room - 1 || bars.map(\.lane).max() ?? 0 < room }) { bar in
                                BarView(bar: bar)
                                    .frame(width: CGFloat(bar.to - bar.from + 1) * (width + 6) - 6 - (bar.startsHere ? 6 : 0) - (bar.endsHere ? 6 : 0),
                                           height: Self.lane - 4)
                                    .offset(x: CGFloat(bar.from) * (width + 6) + (bar.startsHere ? 6 : 0), y: Self.top + CGFloat(bar.lane) * Self.lane)
                            }
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
        }
        .onMoveCommand { move($0, weeks: weeks) }
        .settling(focused, in: $settled)
        .focusSection()
    }

    /// Past the side is the next or previous week, past the bottom the next month.
    private func move(_ direction: MoveCommandDirection, weeks: Int) {
        guard let focused, focused == settled else { return }
        switch direction {
        case .left where focused % 7 == 0: model.move(days: -7)
        case .right where focused % 7 == 6: model.move(days: 7)
        case .down where focused / 7 == weeks - 1: model.go(1)
        default: break
        }
    }
}

private extension View {
    /// tvOS reports a press after it has moved the highlight, so the press
    /// that arrives at the edge looks just like one that goes past it. The
    /// difference is whether the highlight was already there: this keeps
    /// where it was until a moment after it moves.
    func settling(_ focused: Int?, in settled: Binding<Int?>) -> some View {
        task(id: focused) {
            try? await Task.sleep(for: .milliseconds(80))
            if !Task.isCancelled { settled.wrappedValue = focused }
        }
    }
}

private struct MonthCell: View {
    @Environment(AppModel.self) private var model
    var day: Day
    var b: Briefing?
    var bars: [BarSegment]
    var room: Int

    var body: some View {
        let isToday = day == model.home?.today
        let isPast = day < model.home?.today ?? day
        Button { model.cover = .day(day) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(day.number == 1 ? day.text(.dateTime.month(.abbreviated).day()) : "\(day.number)")
                        .font(.round(26, .bold))
                        .foregroundStyle(isToday ? .black : .white)
                        .padding(.horizontal, isToday ? 10 : 2)
                        .background { if isToday { Capsule().fill(Theme.sun) } }
                        .fixedSize()
                    if let holiday = Holidays.on(day).first { Text(holiday.emoji).font(.round(24)) }
                    ForEach(b?.bins(day) ?? [], id: \.self) { BinIcon(kind: $0).font(.round(20)) }
                    Spacer(minLength: 0)
                    if let f = b?.page.forecast.first(where: { $0.day == day }), let high = f.high {
                        WeatherIcon(name: f.icon).font(.system(size: 20))
                        Text("\(high)°").font(.round(22, .medium)).fixedSize()
                    }
                }
                .frame(height: MonthView.top - 2)
                Color.clear.frame(height: CGFloat(lanes) * MonthView.lane)
                let events = b?.timed(day) ?? []
                let left = max(0, room - lanes)
                let shown = events.count <= left ? events.count : max(0, left - 1)
                ForEach(events.prefix(shown)) { e in
                    HStack(spacing: 7) {
                        Dots(colors: model.color(of: e), size: 11)
                        Text("\(Text(e.first == day ? e.start.shortClock : "").foregroundStyle(Theme.quiet)) \(e.summary)")
                            .font(.round(22)).lineLimit(1)
                    }
                    .frame(height: MonthView.lane, alignment: .leading)
                }
                if events.count > shown, left > 0 {
                    Text("+\(events.count - shown) more").font(.round(22)).foregroundStyle(Theme.quiet).frame(height: MonthView.lane)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .opacity(isPast ? 0.55 : 1)
        }
        .buttonStyle(.row(14, rest: Theme.raised))
        .accessibilityLabel(spoken)
    }

    private var lanes: Int { (bars.map(\.lane).max() ?? -1) + 1 }

    private var spoken: String {
        ([day.text(.dateTime.weekday(.wide).month(.wide).day())] + Holidays.on(day).map(\.name) + bars.map(\.event.summary)
            + (b?.timed(day) ?? []).map { "\($0.start.clock) \($0.summary)" }).joined(separator: ", ")
    }
}

struct BarView: View {
    @Environment(AppModel.self) private var model
    var bar: BarSegment

    var body: some View {
        let colors = model.color(of: bar.event)
        Text(bar.event.summary).font(.round(22, .medium)).lineLimit(1)
            .foregroundStyle(.black)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(LinearGradient(stops: stripes(colors), startPoint: .leading, endPoint: .trailing),
                        in: .rect(topLeadingRadius: bar.startsHere ? 8 : 0, bottomLeadingRadius: bar.startsHere ? 8 : 0,
                                  bottomTrailingRadius: bar.endsHere ? 8 : 0, topTrailingRadius: bar.endsHere ? 8 : 0))
            .accessibilityHidden(true)
    }

    /// Hard edges between the colors of a shared event, not a blend.
    private func stripes(_ colors: [Color]) -> [Gradient.Stop] {
        colors.enumerated().flatMap { i, c in
            [Gradient.Stop(color: c.bright, location: Double(i) / Double(colors.count)),
             Gradient.Stop(color: c.bright, location: Double(i + 1) / Double(colors.count))]
        }
    }
}

/// Three days or a week, a column each.
struct DaysView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Int?
    @State private var settled: Int?

    var body: some View {
        let count = model.mode.days, first = model.firstDay
        HStack(spacing: count == 3 ? 20 : 10) {
            ForEach(0..<count, id: \.self) { i in
                DayColumn(day: first.adding(i), b: model.shown, isWide: count == 3).focused($focused, equals: i)
            }
        }
        .onMoveCommand { direction in
            guard focused == settled else { return }
            if direction == .left, focused == 0 { model.go(-1) }
            if direction == .right, focused == count - 1 { model.go(1) }
        }
        .settling(focused, in: $settled)
        .focusSection()
    }
}

private struct DayColumn: View {
    @Environment(AppModel.self) private var model
    var day: Day
    var b: Briefing?
    var isWide: Bool

    var body: some View {
        let isToday = day == model.home?.today, holidays = Holidays.on(day)
        Button { model.cover = .day(day) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(day.text(isWide ? .dateTime.weekday(.wide) : .dateTime.weekday(.abbreviated)))
                        .font(.round(isWide ? 34 : 28, .semibold)).fixedSize()
                    Text("\(day.number)").font(.round(isWide ? 44 : 36, .bold)).fixedSize()
                        .foregroundStyle(isToday ? .black : .white).padding(.horizontal, isToday ? 12 : 0)
                        .background { if isToday { Capsule().fill(Theme.sun) } }
                    Spacer(minLength: 0)
                    ForEach(b?.bins(day) ?? [], id: \.self) { BinIcon(kind: $0).font(.round(22)) }
                }
                if let f = b?.page.forecast.first(where: { $0.day == day }) {
                    HStack(spacing: 10) {
                        WeatherIcon(name: f.icon).font(.system(size: 28))
                        Text(f.temperatures).font(.round(26, .medium)).fixedSize()
                        if isWide { Text(f.short).font(.round(24)).foregroundStyle(Theme.quiet).lineLimit(1) }
                    }
                }
                ForEach(holidays, id: \.self) { h in
                    Text("\(h.emoji) \(h.name)").font(.round(24, .medium)).lineLimit(2).foregroundStyle(Theme.rose)
                }
                if let b, !b.events.filter({ $0.covers(day) }).isEmpty || model.briefing(for: day) != nil {
                    Fitting(items: b.bars(day) + b.timed(day)) { e in chip(e) }.frame(maxHeight: .infinity, alignment: .top)
                    ForEach(b.meals(day)) { meal in
                        Label(meal.title, systemImage: "fork.knife").font(.round(24, .medium)).foregroundStyle(Theme.leaf).lineLimit(2)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(isWide ? 22 : 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .buttonStyle(.row(20, rest: Theme.raised))
        .accessibilityLabel(day.text(.dateTime.weekday(.wide).month(.wide).day()))
    }

    private func chip(_ e: CalendarEvent) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !e.bar { Text(isWide ? Briefing.when(e, on: day) : e.first == day ? e.start.clock : "All day").font(.round(isWide ? 24 : 22)).lineLimit(1) }
            Text(e.summary).font(.round(isWide ? 32 : 27, .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if isWide, !e.place.isEmpty { Text(e.place).font(.round(24)).lineLimit(1) }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.black)
        .background(model.color(of: e)[0].bright, in: .rect(cornerRadius: 10))
        .overlay(alignment: .topTrailing) {
            let colors = model.color(of: e)
            if colors.count > 1 { Dots(colors: colors, size: 14).padding(8) }
        }
    }
}
