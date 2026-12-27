import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        ZStack {
            Color.black.ignoresSafeArea()
            if model.source == nil {
                SetupView()
            } else if model.home != nil {
                Main()
            } else {
                Connecting()
            }
            if model.isSlideshow { SlideshowView() }
        }
        .foregroundStyle(.white)
        .fullScreenCover(item: $model.cover) { cover in
            ZStack {
                Color.black.ignoresSafeArea()
                switch cover {
                case .day(let day): DayView(day: day)
                case .recipe(let recipe, let shared): RecipeView(recipe: recipe, shared: shared)
                case .shopping: ShoppingView()
                case .settings: SettingsView()
                case .leftover(let leftover): LeftoverView(leftover: leftover)
                }
                if model.isSlideshow { SlideshowView() }
            }
            .foregroundStyle(.white)
            .overlay(alignment: .bottom) { LeavingBanner() }
        }
        .overlay(alignment: .bottom) { if model.cover == nil, !model.isSlideshow { LeavingBanner() } }
    }
}

private struct Main: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Header()
            Group {
                switch model.mode {
                case .dashboard: DashboardView()
                case .threeDays, .week: DaysView()
                case .month: MonthView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.top, -14)         // the title-safe area is generous; the calendar needs the height
        .padding(.bottom, -24)
        // Back returns to this week first. From there it leaves the app, as on every Apple TV.
        .onExitCommand(perform: model.isCurrent ? nil : { model.goToday() })
        .onPlayPauseCommand { model.startSlideshow() }
    }
}

private struct Header: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.round(46, .bold)).lineLimit(1).minimumScaleFactor(0.7)
                if let problem = model.problem {
                    Label(problem, systemImage: "wifi.exclamationmark")
                        .font(.round(22)).foregroundStyle(Theme.coral).lineLimit(1).minimumScaleFactor(0.7)
                } else if let problem = model.home?.problems.first {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.round(22)).foregroundStyle(Theme.sun).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            Spacer(minLength: 20)
            if let recipe = model.home?.recipe {
                Button { model.cover = .recipe(recipe, shared: true) } label: {
                    Label("Recipe", systemImage: "fork.knife")
                }
                .buttonStyle(TVButton())
            }
            if model.mode != .dashboard {
                Button { model.go(-1) } label: { Image(systemName: "chevron.left").accessibilityLabel("Earlier") }
                    .buttonStyle(TVButton(pad: 18))
                Button("Today") { model.goToday() }.buttonStyle(TVButton(isOn: false))
                Button { model.go(1) } label: { Image(systemName: "chevron.right").accessibilityLabel("Later") }
                    .buttonStyle(TVButton(pad: 18))
                Rectangle().fill(Theme.line).frame(width: 2, height: 36).padding(.horizontal, 8)
            }
            ForEach(AppModel.Mode.allCases) { mode in
                Button(mode.rawValue) { model.mode = mode }
                    .buttonStyle(TVButton(isOn: model.mode == mode))
                    .accessibilityAddTraits(model.mode == mode ? .isSelected : [])
            }
            Button { model.cover = .settings } label: { Image(systemName: "gearshape.fill").accessibilityLabel("Settings") }
                .buttonStyle(TVButton(pad: 18))
            Text(model.now.clock).font(.round(46, .semibold)).monospacedDigit().padding(.leading, 14).fixedSize()
        }
        .font(.round(28, .medium))
        .focusSection()
    }

    private var title: String {
        let day = model.firstDay
        switch model.mode {
        case .dashboard: return (model.home?.today ?? day).text(.dateTime.weekday(.wide).month(.wide).day())
        case .month:
            // Named for the month most of the page is in.
            return day.adding(((model.home?.weeks ?? 5) * 7) / 2).text(.dateTime.month(.wide).year())
        case .threeDays, .week:
            let last = day.adding(model.mode.days - 1)
            let from = day.text(.dateTime.month(.wide).day())
            return from + " – " + (day.month == last.month ? "\(last.number)" : last.text(.dateTime.month(.wide).day()))
        }
    }
}

private struct Connecting: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 30) {
            if let problem = model.problem {
                Text(problem).font(.round(36)).multilineTextAlignment(.center).frame(maxWidth: 1000)
                Text("It keeps trying by itself.").font(.round(28)).foregroundStyle(Theme.quiet)
                Button("Use a different link") { model.disconnect() }
                    .font(.round(30, .medium)).buttonStyle(TVButton(isOn: true))
            } else {
                ProgressView()
                Text("Getting the calendar").font(.round(32)).foregroundStyle(Theme.quiet)
            }
        }
    }
}

struct LeavingBanner: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isOnOK: Bool

    var body: some View {
        if let event = model.leaving.first, let briefing = model.briefing {
            HStack(spacing: 30) {
                Image(systemName: "car.fill").font(.round(44))
                VStack(alignment: .leading, spacing: 2) {
                    Text(briefing.leaveText(event)).font(.round(38, .bold)).lineLimit(1)
                    Text([event.leave.map { "\($0.minutes) min drive" }, event.place, "starts \(event.start.clock)"]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
                        .font(.round(26)).lineLimit(1)
                }
                Spacer()
                // The highlight comes here by itself. The worst a stray click
                // can then do is put this reminder away.
                Button("OK") { model.dismissLeaving(event) }
                    .font(.round(30, .semibold)).buttonStyle(TVButton(isOn: true)).focused($isOnOK)
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 40).padding(.vertical, 20)
            .background(Theme.sun, in: .rect(cornerRadius: 30))
            .focusSection()
            .task(id: event.id) {
                try? await Task.sleep(for: .milliseconds(200))      // it can't take the highlight before it's on screen
                isOnOK = true
            }
        }
    }
}
