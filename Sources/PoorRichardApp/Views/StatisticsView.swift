import Charts
import PoorRichardCore
import SwiftUI

/// Numbers and trends of the finished nights.
struct StatisticsView: View {
    let model: AppModel
    @State private var period: Statistics.Period
    @State private var content: Content?

    init(model: AppModel, period: Statistics.Period = .fourWeeks) {
        self.model = model
        _period = State(initialValue: period)
    }

    private struct Source: Equatable {
        var nights: [NightRecord]
        var period: Statistics.Period
        var zone: TimeZone
    }

    /// The model changes each second, so the view keeps the result until a night or the period changes.
    private struct Content {
        var statistics: Statistics
        var words: [ReasonWords.Word]
    }

    var body: some View {
        ScrollView {
            if let content {
                VStack(alignment: .leading, spacing: 28) {
                    StatisticsTiles(statistics: content.statistics, period: period, text: model.text)
                    // One bar shows no trend.
                    let hasTrend = content.statistics.steps.count > 1
                    if hasTrend { CleanChart(statistics: content.statistics, text: model.text) }
                    BedChart(statistics: content.statistics, text: model.text)
                    if hasTrend { BorrowChart(statistics: content.statistics, text: model.text) } else { Text("More charts come after 8 nights.").foregroundStyle(.secondary) }
                    ReasonList(reasons: content.statistics.reasons, words: content.words, text: model.text)
                        .id("\(period) \(content.statistics.reasons.count)") // The selected word belongs to one list of reasons.
                }
                .padding(20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity) // An empty scroll view shrinks, and it hides the overlay.
        .overlay {
            if content == nil {
                ContentUnavailableView("No statistics", systemImage: "chart.bar", description: Text("They start after your first night."))
            }
        }
        .toolbar {
            Picker("Period", selection: $period) {
                ForEach(Statistics.Period.allCases, id: \.self) { Text(model.text.name($0)).tag($0) }
            }
            .pickerStyle(.segmented)
        }
        .navigationTitle("Statistics")
        .onChange(of: Source(nights: model.engine.state.nights, period: period, zone: model.text.timeZone), initial: true) { _, source in
            content = Statistics(nights: source.nights, period: source.period, timeZone: source.zone).map {
                Content(statistics: $0, words: ReasonWords.common(in: $0.reasons.map(\.text)))
            }
        }
    }
}

// MARK: Numbers

private struct StatisticsTiles: View {
    let statistics: Statistics
    let period: Statistics.Period
    let text: Phrases

    var body: some View {
        let now = statistics.totals, before = statistics.before
        Grid(horizontalSpacing: 12) {
            GridRow {
                tile("Successful nights", now.cleanShare.map(text.percent), [text.cleanNights(now)], before?.cleanShare.map(text.percent))
                tile("Average time to bed", now.averageCheckIn.map(text.clock(minutesAfterNoon:)),
                     [now.averageLateness.map(text.lateness), "Known for \(text.nights(now.checkIns.count))"], before?.averageCheckIn.map(text.clock(minutesAfterNoon:)))
                tile("Borrowed time", text.duration(now.borrowedMinutes),
                     [now.borrowedNights == 0 ? nil : "On \(text.nights(now.borrowedNights))", now.emergencies == 0 ? nil : now.emergencies == 1 ? "Also 1 emergency unlock" : "Also \(now.emergencies) emergency unlocks"],
                     before.map { text.duration($0.borrowedMinutes) })
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func tile(_ title: String, _ value: String?, _ details: [String?], _ before: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            Text(value ?? "–").font(.title.weight(.semibold)).padding(.bottom, 2)
            ForEach(details.compactMap { $0 }, id: \.self) { Text($0).font(.callout) }
            if let before { Text("Previous \(text.name(period)): \(before)").font(.callout).foregroundStyle(.secondary) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

// MARK: Charts

/// The parts that are the same in each chart: the title, the time axis, and the values under the pointer.
private struct TrendChart<Marks: ChartContent, Legend: View>: View {
    let title: String
    let statistics: Statistics
    let text: Phrases
    let values: ClosedRange<Double>
    let ticks: [Double]
    let label: (Double) -> String
    /// The text for the day under the pointer. VoiceOver reads the same texts.
    let details: (SleepDay) -> String?
    /// The nights with a mark of their own. Nil if each week or month has one mark.
    var nights: [SleepDay]?
    @ViewBuilder let legend: Legend
    /// The parameter is the width of a bar.
    @ChartContentBuilder let marks: (CGFloat) -> Marks
    @State private var pointer: SleepDay?
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var width: CGFloat = 600

    private var days: [SleepDay] {
        let first = statistics.steps[0].first, last = statistics.steps.last!.last
        return Array(sequence(first: first) { $0 < last ? $0.next : nil })
    }

    /// At most 7 labels. A month has its label below its bar. A week has its label at its first day.
    private var labels: [(date: Date, text: String)] {
        let steps = statistics.steps, distance = (steps.count + 6) / 7
        var year: Int?
        return stride(from: 0, to: steps.count, by: distance).map { i in
            let step = steps[i]
            guard statistics.isMonthly else { return (text.noon(step.first), text.shortDay(step.first)) }
            defer { year = step.first.year }
            return (text.middle(step), text.shortMonth(step.first, withYear: year != step.first.year))
        }
    }

    /// Bars never touch. The first and the last month can be short, so their bars can be near to the next one.
    private func barWidth(_ days: Int) -> CGFloat {
        let middles = statistics.steps.map(text.middle)
        let distance = zip(middles, middles.dropFirst()).map { $1.timeIntervalSince($0) / 86_400 }.min() ?? Double(days)
        return min(24, max(2, 0.7 * width * distance / CGFloat(days)))
    }

    private var gridColor: Color { .secondary.opacity(contrast == .increased ? 0.6 : 0.25) }

    var body: some View {
        let labels = labels
        let days = days, domain = text.noon(days[0]).addingTimeInterval(-43_200)...text.noon(days.last!).addingTimeInterval(43_200)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                Text(pointer.flatMap(details) ?? " ").font(.callout.monospacedDigit()).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            legend
            Chart {
                marks(barWidth(days.count))
                if let pointer {
                    RuleMark(x: .value("Day", text.noon(pointer))).foregroundStyle(Color.secondary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1))
                }
            }
            .chartXScale(domain: domain, range: .plotDimension(padding: 12))
            .chartYScale(domain: values)
            .chartXAxis {
                AxisMarks(values: labels.map(\.date)) { mark in
                    if !statistics.isMonthly { AxisTick(length: 4, stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(gridColor) }
                    AxisValueLabel(anchor: .top, collisionResolution: .disabled, verticalSpacing: 6) { Text(labels[mark.index].text).fixedSize() }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: ticks) { mark in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(gridColor)
                    AxisValueLabel { if let value = mark.as(Double.self) { Text(label(value)).monospacedDigit().frame(width: 52, alignment: .trailing) } }
                }
            }
            .chartOverlay { chart in
                GeometryReader { space in
                    let plot = chart.plotFrame.map { space[$0] } ?? .zero
                    Rectangle().fill(.clear).contentShape(.rect)
                        .onContinuousHover { phase in
                            guard case .active(let point) = phase, plot.contains(point), let date: Date = chart.value(atX: point.x - plot.minX) else { return pointer = nil }
                            pointer = days.min { abs(text.noon($0).timeIntervalSince(date)) < abs(text.noon($1).timeIntervalSince(date)) }
                        }
                        .onChange(of: plot.width, initial: true) { width = plot.width }
                }
            }
            .accessibilityChildren { // Swift Charts would join the marks of some nights into one element without a useful name.
                ForEach(nights ?? statistics.steps.map(\.first), id: \.self) { Text(details($0) ?? "") }
            }
            .frame(height: 150)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

extension Phrases {
    /// The place of a night on the time axis.
    fileprivate func noon(_ day: SleepDay) -> Date { day.date(at: ClockTime(12), in: timeZone) }
    fileprivate func middle(_ step: Statistics.Step) -> Date { noon(step.first).addingTimeInterval(noon(step.last).timeIntervalSince(noon(step.first)) / 2) }
}

extension Statistics {
    fileprivate func step(_ day: SleepDay) -> Step? { steps.first { $0.first <= day && day <= $0.last } }
    fileprivate var stepName: String { isMonthly ? "month" : "week" }
}

private struct CleanChart: View {
    let statistics: Statistics
    let text: Phrases

    var body: some View {
        TrendChart(title: "Successful nights each \(statistics.stepName)", statistics: statistics, text: text, values: 0...1, ticks: [0, 0.5, 1], label: text.percent,
                   details: { statistics.step($0).map { "\(text.range($0, isMonth: statistics.isMonthly)): \(value($0))" } }) {} marks: { width in
            ForEach(statistics.steps, id: \.first) { step in
                BarMark(x: .value("Time", text.middle(step)), y: .value("Successful nights", step.totals.cleanShare ?? 0), width: .fixed(width))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    .foregroundStyle(.tint)
            }
        }
    }

    private func value(_ step: Statistics.Step) -> String { step.totals.nights == 0 ? "Without the Mac" : text.cleanNights(step.totals) }
}

private struct BorrowChart: View {
    let statistics: Statistics
    let text: Phrases

    var body: some View {
        let most = statistics.steps.map(\.totals.borrowedMinutes).max() ?? 0
        if most > 0 {
            let tick = [5, 10, 15, 30, 60, 120, 300, 600].first { $0 * 4 >= most } ?? 1200
            let top = (most + tick - 1) / tick * tick
            TrendChart(title: "Borrowed minutes each \(statistics.stepName)", statistics: statistics, text: text, values: 0...Double(top),
                       ticks: stride(from: 0, through: top, by: tick).map(Double.init), label: { "\(Int($0))" },
                       details: { statistics.step($0).map { "\(text.range($0, isMonth: statistics.isMonthly)): \(text.duration($0.totals.borrowedMinutes))" } }) {} marks: { width in
                ForEach(statistics.steps, id: \.first) { step in
                    BarMark(x: .value("Time", text.middle(step)), y: .value("Borrowed minutes", Double(step.totals.borrowedMinutes)), width: .fixed(width))
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                        .foregroundStyle(.orange)
                }
            }
        }
    }
}

/// One mark for each night, or the average of each month. The y-axis is the clock time.
private struct BedChart: View {
    let statistics: Statistics
    let text: Phrases

    private struct Mark {
        var day: Date
        var time: Double
        var bedtime: Double
        var isLate: Bool
    }

    private var marks: [Mark] {
        guard statistics.isMonthly else {
            return statistics.totals.checkIns.map { Mark(day: text.noon($0.day), time: $0.minutesAfterNoon, bedtime: $0.bedtime, isLate: $0.isLate) }
        }
        return statistics.steps.compactMap { step in
            guard let time = step.totals.averageCheckIn, let bedtime = step.totals.averageBedtime else { return nil }
            return Mark(day: text.middle(step), time: time, bedtime: bedtime, isLate: time > bedtime)
        }
    }

    var body: some View {
        let marks = marks
        if marks.count > 1, let first = marks.first, let last = marks.last {
            let times = marks.flatMap { [$0.time, $0.bedtime] }
            let low = (times.min()! / 30).rounded(.down) * 30, high = max(low + 60, (times.max()! / 30).rounded(.up) * 30)
            let tick = [30.0, 60, 120].first { (high - low) / $0 <= 4 } ?? 240
            TrendChart(title: statistics.isMonthly ? "Average time to bed each month" : "Time to bed each night", statistics: statistics, text: text, values: low...high,
                       ticks: Array(stride(from: (low / tick).rounded(.up) * tick, through: high, by: tick)), label: text.clock(minutesAfterNoon:), details: details,
                       nights: statistics.isMonthly ? nil : statistics.totals.checkIns.map(\.day)) {
                HStack(spacing: 14) {
                    key(statistics.isMonthly ? "Before bedtime" : "By bedtime") { Image(systemName: "circle.fill").foregroundStyle(.green) }
                    key("After bedtime") { Image(systemName: "diamond.fill").foregroundStyle(.orange) }
                    key("Bedtime") { Line().stroke(.secondary, style: Line.style).frame(width: 22, height: 2) }
                }
                .font(.caption).imageScale(.small).accessibilityHidden(true)
            } marks: { _ in
                // The line covers the full width, also if the first and the last night have no time.
                ForEach([(text.noon(statistics.steps[0].first), first.bedtime)] + marks.map { ($0.day, $0.bedtime) } + [(text.noon(statistics.steps.last!.last), last.bedtime)], id: \.0) { day, bedtime in
                    LineMark(x: .value("Night", day), y: .value("Bedtime", bedtime))
                }
                .interpolationMethod(.stepCenter).lineStyle(Line.style).foregroundStyle(Color.secondary)
                ForEach(marks, id: \.day) { mark in
                    PointMark(x: .value("Night", mark.day), y: .value("Time to bed", mark.time))
                        .symbol { (mark.isLate ? AnyShape(Diamond()) : AnyShape(Circle())).fill(mark.isLate ? .orange : .green).frame(width: mark.isLate ? 10 : 8, height: mark.isLate ? 10 : 8) }
                }
            }
        }
    }

    private func details(_ day: SleepDay) -> String? {
        if statistics.isMonthly {
            guard let step = statistics.step(day) else { return nil }
            guard let time = step.totals.averageCheckIn, let lateness = step.totals.averageLateness else { return "\(text.range(step, isMonth: true)): no time" }
            return "\(text.range(step, isMonth: true)): \(text.clock(minutesAfterNoon: time)), \(text.lateness(lateness).lowercasedFirst)"
        }
        guard let night = statistics.totals.checkIns.first(where: { $0.day == day }) else { return "\(text.shortDay(day)): no time" }
        return "\(text.shortDay(day)): \(text.clock(minutesAfterNoon: night.minutesAfterNoon)), bedtime \(text.clock(minutesAfterNoon: night.bedtime))"
    }

    private func key(_ name: String, @ViewBuilder symbol: () -> some View) -> some View {
        HStack(spacing: 5) {
            symbol()
            Text(name).foregroundStyle(.secondary)
        }
    }
}

private struct Line: Shape {
    static let style = StrokeStyle(lineWidth: 1.5, dash: [6, 4])
    func path(in rect: CGRect) -> Path { Path { $0.move(to: CGPoint(x: rect.minX, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) } }
}

private struct Diamond: Shape {
    func path(in rect: CGRect) -> Path {
        Path { $0.addLines([CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY), CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.midY)]); $0.closeSubpath() }
    }
}

extension String {
    fileprivate var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

// MARK: Reasons

/// The typed reasons, newest first. A click on a frequent word shows only its reasons.
private struct ReasonList: View {
    let reasons: [Statistics.Reason]
    let words: [ReasonWords.Word]
    let text: Phrases
    @State private var selected: ReasonWords.Word?
    @State private var showsAll = false
    private static let short = 8

    var body: some View {
        let shown = reasons.enumerated().filter { selected?.reasons.contains($0.offset) ?? true }.map(\.element)
        VStack(alignment: .leading, spacing: 12) {
            Text("Your reasons for extra time").font(.headline)
            if reasons.isEmpty { Text("You used no extra time.").foregroundStyle(.secondary) }
            if !words.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Frequent words").font(.callout).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
                        ForEach(words) { word in
                            Toggle(isOn: Binding(get: { selected == word }, set: { selected = $0 ? word : nil })) {
                                HStack {
                                    Text(word.text).lineLimit(1).truncationMode(.tail)
                                    Spacer(minLength: 4)
                                    Text("\(word.reasons.count)").monospacedDigit().opacity(0.7)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .toggleStyle(.button)
                            .help("Shows only the reasons with this word")
                            .accessibilityLabel("\(word.text), \(word.reasons.count) reasons")
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(shown.prefix(showsAll ? .max : Self.short).enumerated()), id: \.element.time) { i, reason in
                    if i > 0 { Divider() }
                    row(reason).padding(.vertical, 8)
                }
            }
            if shown.count > Self.short { Button(showsAll ? "Show fewer" : "Show all \(shown.count)") { showsAll.toggle() } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ reason: Statistics.Reason) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(text.shortDay(reason.day, withYear: reason.day.year != reasons[0].day.year)).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
            Text(reason.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            Text(reason.minutes.map(text.minutes) ?? "Emergency unlock").foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
