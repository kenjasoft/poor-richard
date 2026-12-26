import ApplicationServices
import PoorRichardCore
import SwiftUI

struct SettingsView: View {
    enum Section: String, CaseIterable, Identifiable {
        case schedule = "Schedule", checkIn = "Check-In", protection = "Protection"
        var id: Self { self }
        var symbol: String {
            switch self {
            case .schedule: "calendar.badge.clock"
            case .checkIn: "bed.double"
            case .protection: "lock.shield"
            }
        }
    }

    let model: AppModel
    @State private var section: Section? = .schedule
    @State private var draft: RuleSettings
    @State private var problems: [RuleSettings.Problem] = []

    init(model: AppModel) {
        self.model = model
        _draft = State(initialValue: model.engine.newestSettings)
    }

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $section) { Label($0.rawValue, systemImage: $0.symbol) }
                .navigationSplitViewColumnWidth(190)
        } detail: {
            Form {
                switch section ?? .schedule {
                case .schedule: schedule
                case .checkIn: ChecklistEditor(items: $draft.checklist)
                case .protection: ProtectionSection()
                }
                if !problems.isEmpty {
                    SwiftUI.Section {
                        ForEach(problems, id: \.self) { problem in
                            Label(model.text.problem(problem), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                    } footer: { Text("Poor Richard saves the settings when this is correct.") }
                } else if model.engine.state.pending != nil {
                    Label("Starts tomorrow night.", systemImage: "clock").foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle((section ?? .schedule).rawValue)
        }
        .frame(minWidth: 640, minHeight: 440)
        .onChange(of: draft) { problems = model.changeSettings(to: draft) }
    }

    @ViewBuilder private var schedule: some View {
        SwiftUI.Section("Evening") {
            time("Lock time", $draft.lockTime)
            time("Bedtime", $draft.bedtime)
            Stepper("Wind-down: \(draft.windDownMinutes) minutes before lock time", value: $draft.windDownMinutes,
                    in: RuleSettings.windDownRange, step: 15)
        }
        SwiftUI.Section("Morning") {
            time("Wake time", $draft.wakeTime)
            time("Morning window starts", $draft.morningWindowStart)
            time("Morning window ends", $draft.morningWindowEnd)
        }
    }

    private func time(_ title: LocalizedStringKey, _ value: Binding<ClockTime>) -> some View {
        DatePicker(title, selection: Binding(
            get: { Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: value.wrappedValue.hour, minute: value.wrappedValue.minute))! },
            set: {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                value.wrappedValue = ClockTime(parts.hour ?? 0, parts.minute ?? 0)
            }), displayedComponents: .hourAndMinute)
    }
}

private struct ChecklistEditor: View {
    @Binding var items: [String]
    @State private var newItem = ""

    private var trimmed: String { newItem.trimmingCharacters(in: .whitespaces) }
    private var isFull: Bool { items.count >= RuleSettings.maximumChecklistItems }

    var body: some View {
        SwiftUI.Section {
            // Positions identify the items, because two items can have the same text.
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack {
                    Text(item)
                    Spacer()
                    Button("Move up", systemImage: "chevron.up") { items.swapAt(index, index - 1) }.disabled(index == 0)
                    Button("Move down", systemImage: "chevron.down") { items.swapAt(index, index + 1) }.disabled(index == items.count - 1)
                    Button("Remove", systemImage: "minus.circle", role: .destructive) { items.remove(at: index) }
                }
                .buttonStyle(.borderless)
                .labelStyle(.iconOnly)
            }
            HStack {
                TextField("New item", text: $newItem, prompt: Text("Teeth, alarm set, phone outside the bedroom")).labelsHidden().onSubmit(add)
                Button("Add", action: add).disabled(trimmed.isEmpty || isFull)
            }
        } header: { Text("Checklist") } footer: {
            Text(isFull ? "The checklist is full." : "You see these items when you go to bed. You can confirm with items that are not checked.")
        }
    }

    private func add() {
        guard !trimmed.isEmpty, !isFull else { return }
        items.append(trimmed)
        newItem = ""
    }
}

private struct ProtectionSection: View {
    @State private var isTrusted = AXIsProcessTrusted()

    var body: some View {
        SwiftUI.Section {
            LabeledContent("Accessibility permission") {
                if isTrusted {
                    Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("Allow…") {
                        // The value of kAXTrustedCheckOptionPrompt. Swift 6 does not accept the global C variable.
                        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                    }
                }
            }
        } footer: {
            Text("With this permission, system shortcuts such as Cmd-Shift-5 cannot interrupt the lock screen.")
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                isTrusted = AXIsProcessTrusted()
            }
        }
    }
}
