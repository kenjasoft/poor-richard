import PoorRichardCore
import SwiftUI

/// The wait before an app opens, and the notices about apps that close or cannot open.
struct AppLimitView: View {
    let model: AppModel

    private var limits: AppLimits { model.appLimits }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(limits.waits) { wait in
                HStack(spacing: 10) {
                    if let icon = WorkspaceApps.icon(wait.id) { Image(nsImage: icon).resizable().frame(width: 32, height: 32).accessibilityHidden(true) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(wait.name) opens in \(model.text.timer(from: model.now, to: wait.end))").font(.headline).monospacedDigit()
                        Text("Do you need it tonight?").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                Button { limits.cancelWait(wait.id) } label: { Text("Do not open").frame(maxWidth: .infinity) }
            }
            if let notice = limits.notice {
                if !limits.waits.isEmpty { Divider() }
                Label(model.text.title(notice), systemImage: model.text.symbol(notice)).font(.headline)
                Text(model.text.detail(notice, now: model.now, wakeTime: model.engine.tonight.wakeTime)).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Button { limits.closeNotice() } label: { Text("OK").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
