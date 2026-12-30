import PoorRichardCore
import SwiftUI

/// The left mark (Mac) and the right mark (bed) of a night. Each state has its own shape, not only its own color.
struct MacMark: View {
    let result: MacResult

    var body: some View {
        switch result {
        case .onTime: Image(systemName: "desktopcomputer").symbolVariant(.fill).foregroundStyle(.green)
        case .borrowed(let minutes):
            HStack(spacing: 2) {
                Image(systemName: "desktopcomputer").symbolVariant(.fill).foregroundStyle(.orange)
                Text("\(minutes)").font(.caption2.bold().monospacedDigit())
            }
        case .emergency: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
        }
    }
}

struct BedMark: View {
    let result: BedResult

    var body: some View {
        switch result {
        case .onTime: Image(systemName: "bed.double.fill").foregroundStyle(.green)
        case .late:
            Image(systemName: "bed.double").overlay(alignment: .topTrailing) {
                Image(systemName: "clock.fill").font(.system(size: 8)).offset(x: 5, y: -4)
            }
            .foregroundStyle(.orange)
        case .none:
            Image(systemName: "bed.double").font(.caption2).foregroundStyle(.secondary).padding(3)
                .overlay { Circle().stroke(.secondary, style: StrokeStyle(lineWidth: 1, dash: [2, 2])).frame(width: 22, height: 22) }
        }
    }
}

/// One mark for each of the last 7 nights, oldest first.
struct WeekMarks: View {
    let model: AppModel

    var body: some View {
        let last = model.engine.tonight.day
        HStack {
            ForEach((1...7).reversed(), id: \.self) { ago in
                let day = last.advanced(by: -ago)
                let night = model.engine.state.night(day)
                mark(night)
                    .frame(maxWidth: .infinity)
                    .help(night.map { "\(model.text.day(day)): \(model.text.result($0.status))" } ?? "")
                    .accessibilityElement()
                    .accessibilityLabel(model.text.accessibilityLabel(day, night: night, tonight: model.engine.tonight))
                    .accessibilityHidden(night == nil)
            }
        }
    }

    @ViewBuilder private func mark(_ night: NightRecord?) -> some View {
        switch night.map({ NightMark($0.status) }) {
        case .clean: Image(systemName: "circle.fill").foregroundStyle(.tint)
        case .missedByMac: Image(systemName: "circle.lefthalf.filled").foregroundStyle(.orange)
        case .missedByBed: Image(systemName: "clock.badge").symbolRenderingMode(.monochrome).foregroundStyle(.orange)
        case .away: Image(systemName: "moon.zzz").foregroundStyle(.secondary)
        case nil: Image(systemName: "circle.dotted").foregroundStyle(.tertiary)
        }
    }
}

/// For labels below each other: the symbols have different widths, but their centers and the start of the text are in line.
struct ColumnLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.frame(width: 20)
            configuration.title
        }
    }
}

/// A list of events, for the morning panel and the day details.
struct EventLines: View {
    let lines: [Phrases.Line]

    var body: some View {
        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.text)
                    if let detail = line.detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
                }
                .fixedSize(horizontal: false, vertical: true)
            } icon: { Image(systemName: line.symbol).foregroundStyle(.secondary) }
            .labelStyle(ColumnLabelStyle())
            .accessibilityElement(children: .combine)
        }
    }
}
