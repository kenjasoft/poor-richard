import ApplicationServices
import PoorRichardContent
import PoorRichardCore
import SwiftUI

struct SettingsView: View {
    enum Section: String, CaseIterable, Identifiable {
        case schedule = "Schedule", windDown = "Wind-Down", borrowing = "Borrowing", checkIn = "Bedtime Checklist", rewards = "Rewards", protection = "Protection", about = "About"
        var id: Self { self }
        var symbol: String {
            switch self {
            case .schedule: "calendar.badge.clock"
            case .windDown: "sunset"
            case .borrowing: "hourglass"
            case .checkIn: "bed.double"
            case .rewards: "rectangle.stack"
            case .protection: "lock.shield"
            case .about: "info.circle"
            }
        }
    }

    let model: AppModel
    @State private var section: Section?
    @State private var draft: RuleSettings
    @State private var refused: [String] = []
    @State private var step: WindDownStep.Key?

    /// - Parameter draft: changes the values that the window shows first. Only the render tests use it.
    init(model: AppModel, section: Section = .schedule, step: WindDownStep.Key? = nil, draft: (RuleSettings) -> RuleSettings = { $0 }) {
        self.model = model
        _section = State(initialValue: section)
        _step = State(initialValue: step)
        _draft = State(initialValue: draft(model.engine.newestSettings))
    }

    private var isOpen: Bool { model.canEditSettings }
    private var hasChanges: Bool { draft != model.engine.newestSettings }

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $section) { Label($0.rawValue, systemImage: $0.symbol) }
                .navigationSplitViewColumnWidth(190)
        } detail: {
            Form {
                if section == .about {
                    AboutSection()
                } else if section == .checkIn {
                    EmptyView() // The checklist is always open.
                } else if let opening = model.settingsOpenAt {
                    Label("You can change the settings again at \(model.text.clock(opening)).", systemImage: "lock").foregroundStyle(.secondary)
                } else if model.engine.isSetupPeriod {
                    Label("You can change all settings until the first lock time. After that, you can change most of them only in the morning.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
                if model.engine.state.pending != nil, section != .about, section != .checkIn {
                    Label("Some changes start tomorrow night.", systemImage: "clock").foregroundStyle(.secondary)
                }
                Group {
                    switch section ?? .schedule {
                    case .schedule:
                        ScheduleSections(draft: $draft)
                        PlansSection(model: model)
                    case .windDown: WindDownEditor(model: model, draft: $draft, selection: $step)
                    case .borrowing: borrowSection
                    case .checkIn: ChecklistEditor(items: Binding(get: { model.engine.newestSettings.checklist }, set: { model.changeChecklist(to: $0) }))
                    case .rewards: RewardSettings(draft: $draft, text: model.text)
                    case .protection, .about: EmptyView()
                    }
                }
                .disabled(!isOpen && section != .checkIn)
                if section == .rewards { WallpaperSection(model: model) } // It is not a rule, so it is always available.
                if section == .protection {
                    if let isRunning = model.isProtected { ServiceSection(isRunning: isRunning) }
                    AccessibilitySection() // A permission is not a rule, so it is always available.
                    if model.isInstalled { UninstallSection(model: model) }
                }
            }
            .formStyle(.grouped)
            .navigationTitle((section ?? .schedule).rawValue)
            .safeAreaInset(edge: .bottom, spacing: 0) { if isOpen && hasChanges { applyBar } }
        }
        .frame(minWidth: 680, minHeight: 480)
        .onChange(of: draft) { refused = [] }
        .onChange(of: model.engine.newestSettings.checklist) { draft.checklist = $1 } // It saves immediately, so it is never a part of "Apply".
    }

    /// The settings do not save while the user edits, because a stricter value cannot be undone for tonight.
    private var applyBar: some View {
        let problems = refused.isEmpty ? draft.problems.map(model.text.problem) : refused
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                if problems.isEmpty {
                    Text(model.engine.isSetupPeriod ? "The changes start tonight." : "Changes that make the rules stricter start tonight. All other changes start tomorrow night.")
                }
                ForEach(problems, id: \.self) { WarningLabel($0) }
            }
            .font(.callout)
            Spacer()
            Button("Revert") { draft = model.engine.newestSettings }
            Button("Apply") {
                draft.windDownSteps = draft.windDownSteps.inOrder
                refused = model.changeSettings(to: draft).map(model.text.problems) ?? []
            }
                .buttonStyle(.borderedProminent)
                .disabled(!problems.isEmpty)
        }
        .padding(14)
        .background(.bar)
    }

    private var borrowSection: some View {
        SwiftUI.Section {
            Stepper("Borrow \(draft.blockMinutes) minutes at a time", value: $draft.blockMinutes, in: RuleSettings.blockRange, step: 5)
            Stepper("Each borrowed minute costs \(draft.interestRate) minutes", value: $draft.interestRate, in: RuleSettings.interestRange)
            Stepper("Lock at most \(draft.repaymentLimit) minutes earlier each night", value: $draft.repaymentLimit, in: RuleSettings.repaymentRange, step: 15)
        } footer: {
            Text("After you borrow time, the Mac locks earlier on the next nights until you owe nothing. You cannot borrow on these nights. Bedtime and wake time do not change.")
        }
    }
}

struct ScheduleSections: View {
    @Binding var draft: RuleSettings

    var body: some View {
        SwiftUI.Section("Evening") {
            TimePicker(title: "Lock time", time: $draft.lockTime)
            TimePicker(title: "Bedtime", time: $draft.bedtime)
        }
        SwiftUI.Section {
            TimePicker(title: "Wake time", time: $draft.wakeTime)
            TimePicker(title: "Change settings from", time: $draft.morningWindowStart)
            TimePicker(title: "Change settings until", time: $draft.morningWindowEnd)
        } header: { Text("Morning") } footer: { Text("You can change most settings only between these two times. So you cannot make the rules weaker in the evening.") }
    }
}

struct CategorySection: View {
    @Binding var draft: RuleSettings
    let text: Phrases

    var body: some View {
        SwiftUI.Section {
            ForEach(CardCategory.allCases, id: \.self) { category in
                Toggle(isOn: $draft.enabledCategories.contains(category)) { Label(text.name(category), systemImage: text.symbol(category)).labelStyle(ColumnLabelStyle()) }
            }
        } header: { Text("Topics") } footer: {
            Text("A night is successful if you use no extra time and go to bed by bedtime. You can then choose from up to 3 of these topics. If a night is not successful, you get no card. Your next reward then has fewer topics. Successful nights bring the topics back. At least \(RuleSettings.minimumCategories) topics must stay on.")
        }
    }
}

private struct RewardSettings: View {
    @Binding var draft: RuleSettings
    let text: Phrases

    var body: some View {
        CategorySection(draft: $draft, text: text)
        SwiftUI.Section {
            ForEach(WisdomText.allCases, id: \.self) { book in
                Toggle(isOn: $draft.wisdomTexts.contains(book)) {
                    Text(book.title)
                    Text("\(book.author). Translation: \(book.translation)")
                }
            }
        } header: { Text("Wisdom texts") } footer: {
            Text("Without an internet connection, the app can show a wisdom text, a poem, or a chess card in place of another topic.")
        }
    }
}

private struct WallpaperSection: View {
    @Bindable var model: AppModel

    var body: some View {
        SwiftUI.Section {
            Toggle("Use the card picture as wallpaper for the day", isOn: $model.usesCardWallpaper)
        } header: { Text("Wallpaper") } footer: {
            Text("This works with pictures that are at least \(Picture.wallpaperWidth.formatted()) pixels wide. Your own wallpaper comes back at the next wake time.")
        }
    }
}

private extension Binding {
    /// True if the set contains the element. A change adds or removes it.
    func contains<Element: Hashable & Sendable>(_ element: Element) -> Binding<Bool> where Value == Set<Element> {
        Binding<Bool>(get: { wrappedValue.contains(element) }, set: { if $0 { wrappedValue.insert(element) } else { wrappedValue.remove(element) } })
    }
}

struct TimePicker: View {
    let title: LocalizedStringKey
    @Binding var time: ClockTime

    var body: some View {
        DatePicker(title, selection: Binding(
            get: { Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: time.hour, minute: time.minute))! },
            set: {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                time = ClockTime(parts.hour ?? 0, parts.minute ?? 0)
            }), displayedComponents: .hourAndMinute)
    }
}

private struct PlansSection: View {
    let model: AppModel
    @State private var showsSheet = false

    private var plans: [PlannedLateNight] { model.engine.state.plans.filter { $0.day >= model.engine.tonight.day } }

    var body: some View {
        SwiftUI.Section {
            ForEach(plans, id: \.day) { plan in
                HStack {
                    Text(model.text.day(plan.day))
                    Spacer()
                    Text("Lock \(time(plan.lockTime, plan.day)), bedtime \(time(plan.bedtime, plan.day))").foregroundStyle(.secondary)
                    Button("Cancel plan", systemImage: "minus.circle", role: .destructive) { _ = model.cancelPlan(for: plan.day) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            Button("Plan a late night…") { showsSheet = true }
        } header: { Text("Planned late nights") } footer: {
            Text("At most 2 in each month, at least 24 hours before the lock time, and only when you owe no minutes.")
        }
        .sheet(isPresented: $showsSheet) { PlanSheet(model: model) }
    }

    private func time(_ time: ClockTime, _ day: SleepDay) -> String { model.text.clock(day.date(at: time, in: model.time.timeZone)) }
}

struct PlanSheet: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var lockTime: ClockTime
    @State private var bedtime: ClockTime
    @State private var problems: [String] = []

    init(model: AppModel) {
        self.model = model
        let settings = model.engine.newestSettings
        func later(_ time: ClockTime) -> ClockTime { ClockTime((time.hour + 1) % 24, time.minute) }
        _date = State(initialValue: model.engine.tonight.day.next.date(at: ClockTime(12), in: .current))
        _lockTime = State(initialValue: later(settings.lockTime))
        _bedtime = State(initialValue: later(settings.bedtime))
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                DatePicker("Night", selection: $date, in: model.now..., displayedComponents: .date)
                TimePicker(title: "Lock time", time: $lockTime)
                TimePicker(title: "Bedtime", time: $bedtime)
                ForEach(problems, id: \.self) { WarningLabel($0) }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Plan") {
                    let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
                    let day = SleepDay(year: parts.year!, month: parts.month!, day: parts.day!)
                    if let error = model.plan(PlannedLateNight(day: day, lockTime: lockTime, bedtime: bedtime)) {
                        problems = model.text.problems(error)
                    } else { dismiss() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 420, height: 300)
    }
}

struct ChecklistEditor: View {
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
            Text(isFull ? "The checklist is full." : "The lock screen shows these items when you confirm that you are going to bed. You do not have to check all of them.")
        }
    }

    private func add() {
        guard !trimmed.isEmpty, !isFull else { return }
        items.append(trimmed)
        newItem = ""
    }
}

private struct UninstallSection: View {
    let model: AppModel
    @State private var asks = false

    var body: some View {
        SwiftUI.Section {
            if model.canUninstall {
                Button("Uninstall Poor Richard…", role: .destructive) { asks = true }
            } else if model.hasUninstallRequest {
                LabeledContent("You can uninstall the app the next morning, when the settings open.") {
                    Button("Cancel request") { model.cancelUninstall() }
                }
            } else {
                Button("Request to uninstall") { model.requestUninstall() }.disabled(!model.canEditSettings)
            }
        } header: { Text("Uninstall") } footer: {
            if !model.engine.isSetupPeriod { Text("You make the request in one morning, and you uninstall the app in a later morning.") }
        }
        .confirmationDialog("Uninstall Poor Richard?", isPresented: $asks) {
            Button("Uninstall", role: .destructive) { model.uninstall() }
        } message: { Text("This also deletes your history, your notes, and your cards. You cannot undo it.") }
    }
}

private struct ServiceSection: View {
    let isRunning: Bool

    var body: some View {
        SwiftUI.Section {
            LabeledContent("Protection service") {
                if isRunning {
                    StatusLabel(text: "Running")
                } else {
                    WarningLabel("No answer")
                }
            }
        } footer: {
            Text(isRunning ? "This background service locks the Mac on time and stores your history. It starts the app again if the app stops."
                : "The service starts again by itself. If this message stays, install Poor Richard again. Your history and your settings stay.")
        }
    }
}

/// Green text is hard to read on a light background, so only the symbol has a color.
private struct StatusLabel: View {
    let text: LocalizedStringKey
    var body: some View { Label { Text(text) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) } }
}

private struct AboutSection: View {
    private static let page = URL(string: "https://github.com/kenjasoft/poor-richard")!, site = URL(string: "https://kenjasoft.com")!

    var body: some View {
        SwiftUI.Section {
            HStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Poor Richard").font(.title2.bold())
                    Text("Version \(AppVersion.current)").foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            .padding(.vertical, 4)
        } footer: { Text("\u{201C}Rather go to bed supperless than rise in debt.\u{201D} \u{2014} Benjamin Franklin, as Poor Richard") }
        SwiftUI.Section("Links") {
            LabeledContent("Source code and help") { Link("github.com/kenjasoft/poor-richard", destination: Self.page) }
            LabeledContent("Website") { Link("kenjasoft.com", destination: Self.site) }
        }
        SwiftUI.Section {
            license("Program", "MIT License", "LICENSE")
            license("Cards and chess pieces", "Sources and licenses", "CONTENT-LICENSES.md")
        } header: { Text("Licenses") } footer: { Text("Each card also shows its own source and license.") }
    }

    private func license(_ title: LocalizedStringKey, _ name: LocalizedStringKey, _ file: String) -> some View {
        LabeledContent(title) {
            Button(name) {
                guard let url = Bundle.main.resourceURL?.appending(path: file) else { return }
                // A file without a known type has no app, so TextEdit opens both files.
                NSWorkspace.shared.open([url], withApplicationAt: URL(filePath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration())
            }
            .buttonStyle(.link)
        }
    }
}

enum AppVersion {
    static var current: String { of(.main) }
    static func of(_ bundle: Bundle) -> String { bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
}

struct AccessibilitySection: View {
    @State private var isTrusted = AXIsProcessTrusted()

    var body: some View {
        SwiftUI.Section {
            LabeledContent("Accessibility permission") {
                if isTrusted {
                    StatusLabel(text: "Allowed")
                } else {
                    Button("Allow…") {
                        // The value of kAXTrustedCheckOptionPrompt. Swift 6 does not accept the global C variable.
                        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                    }
                }
            }
        } footer: {
            Text("With this permission, keyboard shortcuts such as Cmd-Shift-5 (screenshots) do not work while the Mac is locked. The step \u{201C}Slower scrolling\u{201D} also needs it.")
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                isTrusted = AXIsProcessTrusted()
            }
        }
    }
}
