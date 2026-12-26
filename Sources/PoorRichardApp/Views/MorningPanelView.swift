import PoorRichardCore
import SwiftUI

/// The first thing that the user sees in the morning: the note, then the ledger. Phase 7 adds the reward.
struct MorningPanelView: View {
    let model: AppModel
    let night: NightRecord
    @State var showsLedger = false
    let openNights: () -> Void

    private var note: String? { model.userData.noteBook.text(for: night.day) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let note, !showsLedger {
                Label("Your note from last night", systemImage: "square.and.pencil").font(.title2.bold())
                ScrollView {
                    Text(note).font(.title3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer(minLength: 0)
                button("Continue") { showsLedger = true }
            } else {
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
                    button("Done") { model.closeMorningPanel() }
                }
            }
        }
        .padding(28)
        .frame(width: 460, height: 340)
    }

    private func button(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        HStack {
            Spacer()
            Button(title, action: action).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
        .controlSize(.large)
    }
}
