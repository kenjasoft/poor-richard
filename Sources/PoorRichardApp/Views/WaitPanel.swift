import PoorRichardCore
import SwiftUI

/// The wait before a borrow block or an emergency unlock, then the reason.
struct WaitPanel: View {
    let model: AppModel
    @State private var reason = ""

    var body: some View {
        if let wait = model.pendingWait {
            VStack(alignment: .leading, spacing: 18) {
                Text(wait.kind == .borrow ? "Borrow \(minutes) minutes" : "Emergency unlock").font(.title2.bold())
                Text(cost(wait.kind)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if model.now < wait.end {
                    countdown(wait).frame(maxWidth: .infinity)
                } else {
                    ReasonField(reason: $reason)
                }
                HStack {
                    Button("Cancel") { model.cancelWait() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    if model.now >= wait.end {
                        Button("Unlock for \(minutes) minutes") { model.startSession(reason: reason) }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                            .disabled(!BorrowRules.isValidReason(reason))
                    }
                }
                .controlSize(.large)
            }
        }
    }

    /// A block that reaches bedtime stops at bedtime.
    private var minutes: Int {
        guard model.pendingWait?.kind == .borrow else { return EmergencyRules.sessionMinutes }
        let left = Int((model.engine.tonight.bedtime.timeIntervalSince(max(model.now, model.pendingWait?.end ?? model.now)) / 60).rounded(.up))
        return min(model.engine.state.settings.blockMinutes, max(1, left))
    }

    private func cost(_ kind: PendingWait.Kind) -> String {
        switch kind {
        case .borrow: "For each minute that you use, the Mac locks \(model.engine.state.settings.interestRate) minutes earlier on later nights. At least \(BorrowRules.minimumChargeMinutes) minutes count."
        case .emergency: "The Mac then locks earlier on later nights, \(DebtRules.emergencyDebtMinutes) minutes in total. You can do this one time each night."
        }
    }

    private func countdown(_ wait: PendingWait) -> some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 8)
            Circle()
                .trim(from: 0, to: wait.end.timeIntervalSince(model.now) / wait.end.timeIntervalSince(wait.start))
                .stroke(.tint, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(model.text.timer(from: model.now, to: wait.end)).font(.title.monospacedDigit())
        }
        .frame(width: 130, height: 130)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wait")
        .accessibilityValue(model.text.timer(from: model.now, to: wait.end))
    }
}

private struct ReasonField: View {
    @Binding var reason: String
    @FocusState private var isFocused: Bool

    private var missing: Int { BorrowRules.minimumReasonLength - reason.trimmingCharacters(in: .whitespacesAndNewlines).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Why do you need the Mac now?").font(.headline)
            TextField("Reason", text: $reason, prompt: Text("The app shows you this reason tomorrow morning"))
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .labelsHidden()
                .takesFocus($isFocused)
            Text(missing > 0 ? "\(missing) more characters" : " ").font(.caption).foregroundStyle(.secondary)
        }
    }
}
