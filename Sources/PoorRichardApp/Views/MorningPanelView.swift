import PoorRichardCore
import SwiftUI

/// The first thing that the user sees in the morning: the note, the question about bedtime, the ledger, and the reward.
struct MorningPanelView: View {
    enum Step { case note, question, ledger, reward }

    let model: AppModel
    let openNights: () -> Void
    private let day: SleepDay
    @State private var step: Step

    init(model: AppModel, night: NightRecord, step: Step? = nil, openNights: @escaping () -> Void) {
        self.model = model
        self.openNights = openNights
        day = night.day
        _step = State(initialValue: step ?? (model.userData.noteBook.text(for: night.day) != nil ? .note : Self.afterNote(model, night.day)))
    }

    private static func afterNote(_ model: AppModel, _ day: SleepDay) -> Step { model.morningQuestion?.day == day ? .question : .ledger }

    /// The selection of a card changes the night, so this always reads the newest state.
    private var night: NightRecord? { model.engine.state.night(day) }
    private var hasReward: Bool { night?.reward != nil && night?.cards != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch step {
            case .note: note
            case .question: question
            case .ledger: ledger
            case .reward: if let night { RewardView(model: model, night: night) { model.closeMorningPanel() } }
            }
        }
        .padding(28)
        .frame(width: step == .reward ? 560 : 460, height: step == .reward ? 640 : 340)
    }

    @ViewBuilder private var note: some View {
        Label("Your note from last night", systemImage: "square.and.pencil").font(.title2.bold())
        ScrollView {
            Text(model.userData.noteBook.text(for: day) ?? "").font(.title3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
        Spacer(minLength: 0)
        PanelButton("Continue") { step = Self.afterNote(model, day) }
    }

    @ViewBuilder private var question: some View {
        if let night {
            Label("Last night", systemImage: "moon.stars").font(.title2.bold())
            Spacer(minLength: 0)
            MorningQuestion(model: model, night: night) { step = .ledger }.controlSize(.large)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var ledger: some View {
        if let night {
            Label("Last night", systemImage: "moon.stars").font(.title2.bold())
            Text(model.text.ledger(night, debt: model.engine.state.debt, tonight: model.engine.tonight))
                .font(.title3).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) { EventLines(lines: model.text.events(night)) }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack {
                Button("Open Nights") { model.closeMorningPanel(); openNights() }.buttonStyle(.link)
                if hasReward { PanelButton("Continue") { step = .reward } } else { PanelButton("Done") { model.closeMorningPanel() } }
            }
        }
    }
}

/// "Were you in bed by bedtime?" No answer is the default, because the user must decide.
struct MorningQuestion: View {
    let model: AppModel
    let night: NightRecord
    var done: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.text.morningQuestion(night)).font(.title3.bold())
            Text((night.status.isAway ? "The Mac was off or asleep at lock time. If you answer No, the night does not count. " : "") + "The app cannot check your answer, so it trusts you.").foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                answer("Yes", true).keyboardShortcut("y", modifiers: [])
                answer("No", false).keyboardShortcut("n", modifiers: [])
            }
        }
    }

    private func answer(_ title: LocalizedStringKey, _ value: Bool) -> some View {
        Button {
            model.answerMorningQuestion(value)
            done()
        } label: { Text(title).frame(minWidth: 60) }
    }
}

/// The main button of a panel, at the right side.
struct PanelButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        HStack {
            Spacer()
            Button(title, action: action).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
        .controlSize(.large)
    }
}
