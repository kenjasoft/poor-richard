import PoorRichardCore
import SwiftUI

/// The popover of the menu bar item.
struct MenuBarView: View {
    let model: AppModel
    let openSettings: () -> Void
    @State private var showsNote = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 8) {
                row("Lock time", "lock", model.engine.tonight.lockTime)
                row("Bedtime", "bed.double", model.engine.tonight.bedtime)
                row("Wake time", "sun.max", model.engine.tonight.wakeTime)
            }
            .padding(12)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))

            if model.phase == .windDown {
                if showsNote {
                    Text("Note for the morning").font(.headline)
                    NoteEditor(model: model)
                } else {
                    wide("Note for the morning", "square.and.pencil") { showsNote = true }
                }
                wide("Going to bed early", "bed.double.fill") { model.goToBedEarly() }
                    .help("Locks the Mac now and opens the check-in")
            }
            wide("Settings…", "gearshape", action: openSettings)
            #if DEBUG
            DebugControls(model: model)
            #endif
        }
        .padding(14)
        .frame(width: 280)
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
