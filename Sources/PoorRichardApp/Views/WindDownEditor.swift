import PoorRichardCore
import SwiftUI

/// The list of steps. Phase 6 adds the timeline.
struct WindDownEditor: View {
    let model: AppModel
    @Binding var draft: RuleSettings

    var body: some View {
        SwiftUI.Section {
            Stepper("Starts \(draft.windDownMinutes) minutes before lock time", value: $draft.windDownMinutes, in: RuleSettings.windDownRange, step: 15)
        } header: { Text("Wind-down") } footer: {
            Text("Debt moves the wind-down and all steps earlier, together with the lock time.")
        }
        .onChange(of: draft.windDownMinutes) { _, longest in
            for i in draft.windDownSteps.indices { draft.windDownSteps[i].minutesBefore = min(draft.windDownSteps[i].minutesBefore, longest) }
        }
        SwiftUI.Section {
            // Positions identify the steps. The list keeps its order while the user edits, and "Apply" sorts it.
            ForEach(Array(draft.windDownSteps.enumerated()), id: \.offset) { index, step in
                row(step, Binding(get: { index < draft.windDownSteps.count ? draft.windDownSteps[index] : step },
                                  set: { if index < draft.windDownSteps.count { draft.windDownSteps[index] = $0 } })) {
                    draft.windDownSteps.remove(at: index)
                }
            }
            Menu("Add a step") {
                ForEach(Restriction.allCases, id: \.self) { restriction in
                    Button(model.text.name(restriction), systemImage: model.text.symbol(restriction)) { add(restriction) }
                        .disabled(newStart(restriction) == nil)
                }
            }
            .fixedSize()
        } header: { Text("Steps") } footer: {
            Text("A step stays active until wake time, also during borrowed time. A later step of the same type replaces it.")
        }
    }

    private func row(_ step: WindDownStep, _ binding: Binding<WindDownStep>, remove: @escaping () -> Void) -> some View {
        let name = model.text.name(step.restriction)
        return HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    Text(model.isAvailable(step.restriction) ? model.text.start(step, lockTime: draft.lockTime) : "Not available on this Mac now")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } icon: { Image(systemName: model.text.symbol(step.restriction)).frame(width: 20) }
            Spacer()
            if step.restriction.levels.count > 1 {
                Picker("Level of \(name)", selection: binding.level) {
                    ForEach(step.restriction.levels, id: \.self) { Text(model.text.level($0, of: step.restriction)).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            // A stepper with a visible label fills the full row of a grouped form.
            Text("\(step.minutesBefore) min before").monospacedDigit().accessibilityHidden(true)
            Stepper("Start of \(name)", value: binding.minutesBefore, in: WindDownStep.startRange.lowerBound...draft.windDownMinutes, step: 5)
                .labelsHidden()
                .accessibilityValue("\(step.minutesBefore) minutes before lock time")
            Button("Remove \(name)", systemImage: "minus.circle", role: .destructive, action: remove)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
    }

    private func add(_ restriction: Restriction) {
        guard let start = newStart(restriction) else { return }
        draft.windDownSteps.append(WindDownStep(restriction, minutesBefore: start))
    }

    /// 30 minutes, or the next later time that has no step of this restriction. After that, an earlier time.
    private func newStart(_ restriction: Restriction) -> Int? {
        let used = draft.windDownSteps.filter { $0.restriction == restriction }.map(\.minutesBefore)
        let later = stride(from: 30, through: WindDownStep.startRange.lowerBound, by: -5), earlier = stride(from: 35, through: draft.windDownMinutes, by: 5)
        return later.first { !used.contains($0) } ?? earlier.first { !used.contains($0) }
    }
}
