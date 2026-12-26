#if DEBUG
import AppKit
import PoorRichardCore
import PoorRichardTestSupport
import PoorRichardSystem
import SwiftUI

/// The fake clock and the escape hatch. DEBUG builds only.
struct DebugControls: View {
    let model: AppModel

    var body: some View {
        Divider()
        VStack(alignment: .leading, spacing: 6) {
            Text("Debug — \(model.text.date(model.now)), \(model.text.clock(model.now))").font(.caption).foregroundStyle(.secondary)
            if let clock = model.time as? ScaledTime {
                HStack {
                    jump("Wind-down", clock, model.engine.tonight.windDownStart)
                    jump("Lock", clock, model.engine.tonight.lockTime)
                    jump("Bed", clock, model.engine.tonight.bedtime)
                    jump("Wake", clock, model.engine.tonight.wakeTime)
                }
            }
            HStack {
                if EscapeHatch.isOpen { Button("Close escape hatch") { EscapeHatch.close(); model.update() } }
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .controlSize(.small)
    }

    private func jump(_ title: String, _ clock: ScaledTime, _ date: Date) -> some View {
        Button(title) { clock.jump(to: date); model.update() }.disabled(date <= model.now)
    }
}
#endif
