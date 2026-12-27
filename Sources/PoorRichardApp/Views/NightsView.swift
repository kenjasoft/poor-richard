import PoorRichardCore
import SwiftUI

/// The Nights calendar: one month, with two marks for each night.
struct NightsView: View {
    let model: AppModel
    @State private var month: MonthGrid
    @State private var selected: SleepDay
    /// The day with the open popover.
    @State private var details: SleepDay?
    @FocusState private var isFocused: Bool

    init(model: AppModel) {
        self.model = model
        let today = model.engine.tonight.day
        _month = State(initialValue: MonthGrid(containing: today))
        _selected = State(initialValue: today)
    }

    private var tonight: NightSchedule { model.engine.tonight }
    private var firstWeekday: Int { Calendar.autoupdatingCurrent.firstWeekday }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            HStack(spacing: 6) {
                ForEach(0..<7, id: \.self) { i in
                    Text(Calendar.autoupdatingCurrent.shortStandaloneWeekdaySymbols[(firstWeekday - 1 + i) % 7])
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(Array(month.weeks(firstWeekday: firstWeekday).enumerated()), id: \.offset) { _, week in
                    GridRow {
                        ForEach(0..<7, id: \.self) { i in
                            if let day = week[i] { cell(day) } else { Color.clear }
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain) // Without this, each day tells VoiceOver that it has the focus.
            .accessibilityLabel("Nights of \(model.text.month(month))")
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .onMoveCommand(perform: move)
            .onKeyPress(.return) { show(selected); return .handled }
        }
        .padding(20)
        .onAppear { isFocused = true }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(model.text.month(month)).font(.title.bold())
                Spacer()
                Button("Previous month", systemImage: "chevron.left") { month = month.moved(by: -1) }.labelStyle(.iconOnly)
                Button("Today") {
                    selected = tonight.day
                    month = MonthGrid(containing: tonight.day)
                }
                Button("Next month", systemImage: "chevron.right") { month = month.moved(by: 1) }.labelStyle(.iconOnly)
            }
            let row = CleanRow(nights: model.engine.state.nights)
            Text(model.text.summary(MonthSummary(year: month.year, month: month.month, nights: model.engine.state.nights)))
            Text("Successful nights in a row: \(row.current) · Best: \(row.best)")
            Text("A night is successful if you use no extra time and go to bed by bedtime. You confirm this in the evening or the next morning.").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func cell(_ day: SleepDay) -> some View {
        let night = model.engine.state.night(day)
        return DayCell(model: model, day: day, night: night, isTonight: day == tonight.day, isSelected: isFocused && day == selected)
            .contentShape(.rect)
            .onTapGesture { isFocused = true; show(day) }
            .popover(isPresented: Binding(
                get: { details == day },
                set: { if !$0 && details == day { details = nil } })) {
                DayDetails(model: model, day: day)
            }
            .help(night.flatMap { $0.isSettled ? model.text.result($0.status) : nil } ?? "")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.text.accessibilityLabel(day, night: night, tonight: tonight))
            .accessibilityAddTraits(isFocused && day == selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { show(day) }
    }

    private func show(_ day: SleepDay) {
        selected = day
        details = day == tonight.day || model.engine.state.night(day) != nil ? day : nil
    }

    private func move(_ direction: MoveCommandDirection) {
        details = nil
        let days = switch direction {
        case .left: -1
        case .right: 1
        case .up: -7
        case .down: 7
        @unknown default: 0
        }
        selected = selected.advanced(by: days)
        month = MonthGrid(containing: selected)
        // The keyboard focus stays on the grid, so VoiceOver does not read the new day by itself.
        AccessibilityNotification.Announcement(model.text.accessibilityLabel(selected, night: model.engine.state.night(selected), tonight: tonight)).post()
    }
}

private struct DayCell: View {
    let model: AppModel
    let day: SleepDay
    let night: NightRecord?
    let isTonight: Bool
    let isSelected: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    private var status: NightStatus? { night.flatMap { $0.isSettled ? $0.status : nil } }
    private var isClean: Bool { status?.overall == .clean }

    var body: some View {
        VStack(spacing: 6) {
            Text("\(day.day)")
                .font(.body.weight(isClean || isTonight ? .semibold : .regular))
                .foregroundStyle(isClean ? AnyShapeStyle(.white) : AnyShapeStyle(night == nil && !isTonight ? (contrast == .increased ? .secondary : .tertiary) : .primary))
                .frame(width: 28, height: 28)
                .background { if isClean { Circle().fill(.tint) } }
                .overlay { if isTonight { Circle().stroke(.tint, lineWidth: 2) } }
            marks.font(.body).frame(height: 24)
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity, minHeight: 76, maxHeight: .infinity)
        .background(.quaternary.opacity(night == nil && !isTonight ? 0.15 : 0.4), in: .rect(cornerRadius: 10))
        .overlay { if contrast == .increased { RoundedRectangle(cornerRadius: 10).stroke(.secondary, lineWidth: 1) } }
        .overlay { if isSelected { RoundedRectangle(cornerRadius: 10).stroke(.tint, lineWidth: 2) } }
        .overlay(alignment: .topTrailing) { corner.font(.caption).padding(6) }
    }

    @ViewBuilder private var marks: some View {
        if let status {
            if status.isAway {
                Image(systemName: "moon.zzz").foregroundStyle(.secondary)
            } else {
                HStack(spacing: 9) {
                    MacMark(result: status.mac)
                    BedMark(result: status.bed)
                }
            }
        } else if isTonight {
            let tonight = model.engine.tonight
            Text("\(model.text.clock(tonight.lockTime)) – \(model.text.clock(tonight.wakeTime))")
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    @ViewBuilder private var corner: some View {
        VStack(spacing: 3) {
            if night?.schedule.isPlanned ?? model.engine.state.plans.contains(where: { $0.day == day }) {
                Image(systemName: "calendar.badge.clock").foregroundStyle(.secondary)
            }
            if status?.hasTamper == true { Image(systemName: "exclamationmark.triangle").foregroundStyle(.red) }
        }
    }
}

struct DayDetails: View {
    let model: AppModel
    let day: SleepDay

    var body: some View {
        let night = model.engine.state.night(day)
        let schedule = night?.schedule ?? model.engine.tonight
        VStack(alignment: .leading, spacing: 12) {
            Text(model.text.day(day)).font(.headline)
            EventLines(lines: [
                .init(symbol: "lock", text: "Lock time \(model.text.clock(schedule.lockTime))",
                      detail: schedule.isShiftNight ? "\(model.text.minutes(schedule.shiftMinutes)) earlier, because you owed time" : schedule.isPlanned ? "Planned late night" : nil),
                .init(symbol: "moon", text: "Bedtime \(model.text.clock(schedule.bedtime))"),
            ] + (night.map(model.text.events) ?? []))
            if let night, model.morningQuestion?.day == day { MorningQuestion(model: model, night: night) }
            ForEach([night?.cardID, night?.bonusCardID].compactMap { $0 }.compactMap(model.deck.library.card)) { card in
                Button(card.title, systemImage: model.text.symbol(card.category)) {
                    model.selectedCard = card.id
                    model.mainSection = .collection
                }
                .help("Opens the card in the collection")
            }
            if model.userData.noteBook.text(for: day) != nil {
                Button("Open note", systemImage: "square.and.pencil") {
                    model.selectedNote = day
                    model.mainSection = .notes
                }
            }
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
    }
}
