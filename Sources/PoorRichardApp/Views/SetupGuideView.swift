import PoorRichardCore
import SwiftUI

/// The first window of a new installation. The user learns the rules, agrees to them, and selects the settings.
struct SetupGuideView: View {
    enum Page: Int, CaseIterable { case welcome, rules, times, windDown, checklist, cards, permission, ready }

    let model: AppModel
    let done: () -> Void
    @State private var page: Page
    @State private var draft: RuleSettings
    @AccessibilityFocusState private var isTitleFocused: Bool

    init(model: AppModel, page: Page = .welcome, draft: RuleSettings? = nil, done: @escaping () -> Void) {
        self.model = model
        self.done = done
        _page = State(initialValue: page)
        _draft = State(initialValue: draft ?? model.engine.newestSettings)
    }

    private var text: Phrases { model.text }
    /// Each page shows only the problems of its own settings.
    private var problems: [String] {
        switch page {
        case .times, .windDown, .cards, .ready: draft.problems.map(text.problem)
        default: []
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch page {
                case .welcome: welcome
                case .rules: rules
                case .times: times
                case .windDown: windDown
                case .checklist: form { ChecklistEditor(items: $draft.checklist) }
                case .cards: form { CategorySection(draft: $draft, text: text) }
                case .permission: form { AccessibilitySection() }
                case .ready: ready
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if !problems.isEmpty { // Outside of the scroll area, so it is always visible.
                VStack(alignment: .leading, spacing: 6) { ForEach(problems, id: \.self) { WarningLabel($0) } }.padding(12)
            }
            Divider()
            bar
        }
        .frame(width: 600, height: 650)
        .onChange(of: page) { isTitleFocused = true } // VoiceOver continues at the start of the new page.
    }

    // MARK: Frame

    private var bar: some View {
        HStack {
            Button("Back") { move(-1) }.opacity(page == .welcome ? 0 : 1).disabled(page == .welcome)
            Spacer()
            HStack(spacing: 7) {
                ForEach(Page.allCases, id: \.self) { Circle().fill($0 == page ? Color.primary : .secondary.opacity(0.35)).frame(width: 7, height: 7) }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(page.rawValue + 1) of \(Page.allCases.count)")
            .accessibilityAddTraits(.isStaticText)
            Spacer()
            Button(action: next) { Text(nextTitle).frame(minWidth: 70) }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!problems.isEmpty)
        }
        .controlSize(.large)
        .padding(20)
    }

    private var nextTitle: LocalizedStringKey {
        switch page {
        case .rules: "Agree"
        case .ready: "Start"
        default: "Continue"
        }
    }

    private func next() {
        guard page == .ready else { return move(1) }
        draft.windDownSteps = draft.windDownSteps.inOrder
        if model.finishSetup(with: draft) == nil { done() }
    }

    private func move(_ change: Int) { if let new = Page(rawValue: page.rawValue + change) { page = new } }

    private func header(_ title: LocalizedStringKey, _ symbol: String, _ detail: LocalizedStringKey) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 40)).foregroundStyle(.tint).frame(height: 48).accessibilityHidden(true)
            Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader).accessibilityFocused($isTitleFocused)
            Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 50)
        .padding(.top, 34)
        .padding(.bottom, 10)
    }

    private func form(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            switch page {
            case .times: header("Your times", "clock", "The Mac locks at lock time. You check in before bedtime.")
            case .checklist: header("Your checklist", "checklist", "What do you do before you go to bed? This list is optional.")
            case .cards: header("Your morning cards", "rectangle.stack", "Select the subjects that you like.")
            default: header("One permission", "accessibility", "It makes the lock screen complete. You can also allow it later in the settings.")
            }
            Form {
                content()
            }
            .formStyle(.grouped)
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func fact(_ symbol: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.tint).frame(width: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func facts(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 16, content: content).frame(width: 470, alignment: .leading).padding(.top, 14)
    }

    // MARK: Pages

    private var welcome: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84).accessibilityHidden(true)
                Text("Welcome to Poor Richard").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text("\u{201C}Early to bed and early to rise makes a man healthy, wealthy, and wise.\u{201D}").italic().foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .padding(.top, 34)
            .padding(.bottom, 16)
            facts {
                fact("sunset", "The evening gets quiet", "Before lock time, the Mac becomes less pleasant in small steps.")
                fact("lock", "The Mac locks", "Your apps stay open behind the lock screen. The Mac opens again at wake time.")
                fact("bed.double", "You check in", "Before bedtime, go back to the Mac and confirm that you go to bed. The app trusts your answer.")
                fact("rectangle.stack", "You get a card in the morning", "After a clean night, you select a short card, for example about art or chess. After missed nights, fewer cards show. Clean nights bring them back.")
            }
        }
    }

    private var rules: some View {
        VStack(spacing: 0) {
            header("The rules", "hourglass", "Read them now. In the evening, you cannot change them.")
            facts {
                fact("plus.circle", "You can borrow time", "Between lock time and bedtime, you can open the Mac for \(draft.blockMinutes) minutes at a time. Each minute costs \(draft.interestRate) minutes of debt.")
                fact("arrow.left.circle", "You pay with earlier lock times", "Debt moves the lock time earlier on the next nights, up to \(draft.repaymentLimit) minutes each night. You cannot borrow on these nights. Nobody can delete debt.")
                fact("exclamationmark.circle", "In an emergency", "After bedtime, or on a night with debt, you can open the Mac one time for \(EmergencyRules.sessionMinutes) minutes. You wait \(Int(EmergencyRules.waitSeconds) / 60) minutes, and it costs \(DebtRules.emergencyDebtMinutes) minutes of debt.")
                fact("gearshape", "Settings open only in the morning", "To remove the app, you request it in one morning and complete it in a later morning.")
            }
            Text("Example: you borrow 20 minutes. You owe \(20 * draft.interestRate) minutes. The next night, the Mac locks at \(exampleTime) and not at \(text.time(minutesBefore: 0, lockTime: draft.lockTime)).")
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(width: 470, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
                .padding(.top, 18)
        }
    }

    private var exampleTime: String { text.time(minutesBefore: DebtRules.shift(debt: 20 * draft.interestRate, limit: draft.repaymentLimit), lockTime: draft.lockTime) }

    private var times: some View { form { ScheduleSections(draft: $draft) } }

    private var windDown: some View {
        VStack(spacing: 0) {
            header("Your wind-down", "sunset", "How does the Mac tell you that the evening ends? You can change each step later.")
            VStack(spacing: 10) {
                ForEach(WindDownPreset.allCases, id: \.self) { preset in
                    PresetRow(name: text.name(preset), detail: text.summary(preset), isSelected: WindDownPreset(draft) == preset) { preset.apply(to: &draft) }
                }
            }
            .frame(width: 470)
            .padding(.top, 14)
        }
    }

    private var ready: some View {
        let night = model.engine.firstNight(with: draft)
        return VStack(spacing: 0) {
            header("Ready", "moon.stars", "The first lock is on \(text.date(night.lockTime)) at \(text.clock(night.lockTime)).")
            facts {
                fact("laptopcomputer", "Let the Mac sleep at night", "Do not shut it down. You need it for the check-in.")
                fact("moon.fill", "Look for the moon in the menu bar", "It shows the time until the lock.")
                fact("gearshape", "You can still change everything", "The settings are open until the first lock time. After that, they open each morning from \(text.time(minutesBefore: 0, lockTime: draft.morningWindowStart)) to \(text.time(minutesBefore: 0, lockTime: draft.morningWindowEnd)).")
            }
        }
    }
}

private struct PresetRow: View {
    let name: String
    let detail: String
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: 14) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.headline)
                    Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
            .overlay { if isSelected { RoundedRectangle(cornerRadius: 12).strokeBorder(.tint, lineWidth: 2) } }
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A problem that the user must see. Only the symbol is orange, because orange text is hard to read on a light background.
struct WarningLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Label { Text(text) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Warning: \(text)")
    }
}
