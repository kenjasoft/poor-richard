import PoorRichardCore
import SwiftUI

/// The popover of the menu bar item.
struct MenuBarView: View {
    let model: AppModel
    let openMain: () -> Void
    let openSettings: () -> Void
    var openGuide: () -> Void = {}
    @State private var showsNote = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.activeSession != nil {
                SessionPanelView(model: model)
                Divider()
            }
            if model.needsSetup {
                Text("Poor Richard is not set up yet.").font(.headline)
                Text("The setup guide explains how the app works. The Mac does not lock until you finish it.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                wide("Open the setup guide", "list.bullet.rectangle", action: openGuide)
            } else {
                tonight
            }
            #if DEBUG
            DebugControls(model: model)
            #endif
        }
        .padding(14)
        .frame(width: 280)
    }

    @ViewBuilder private var tonight: some View {
        VStack(spacing: 8) {
            row("Lock time", "lock", model.engine.tonight.lockTime)
            if model.engine.tonight.isShiftNight {
                Text("\(model.text.minutes(model.engine.tonight.shiftMinutes)) earlier, because you owe time")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
            }
            row("Bedtime", "bed.double", model.engine.tonight.bedtime)
            row("Wake time", "sun.max", model.engine.tonight.wakeTime)
            HStack {
                Label("You owe", systemImage: "hourglass")
                Spacer()
                Text(model.text.minutes(model.engine.state.debt)).monospacedDigit().foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
        .labelStyle(ColumnLabelStyle())
        .padding(12)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))

        WeekMarks(model: model)

        if model.phase == .windDown {
            if showsNote {
                Text("Note for the morning").font(.headline)
                NoteEditor(model: model)
            } else {
                wide("Note for the morning", "square.and.pencil") { showsNote = true }
            }
            wide("Go to bed now", "bed.double.fill") { model.goToBedEarly() }
                .help("Locks the Mac now, so you can confirm that you are going to bed")
        }
        wide("Open Poor Richard", "calendar", action: openMain)
        wide("Settings…", "gearshape", action: openSettings)
    }

    private func row(_ title: LocalizedStringKey, _ symbol: String, _ date: Date) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            Text(model.text.clock(date)).monospacedDigit().foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func wide(_ title: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).frame(maxWidth: .infinity) }
            .buttonStyle(.glass)
            .controlSize(.large)
    }
}
