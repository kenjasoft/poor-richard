import PoorRichardCore
import SwiftUI

struct LockView: View {
    let model: AppModel
    let isMain: Bool
    let wallpaper: NSImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var panel: AppModel.LockPanel { isMain ? model.lockPanel : .none }
    /// The clock is small while a card is open, so both fit on a small display.
    private var isCompact: Bool { panel != .none && panel != .goodNight }

    var body: some View {
        ZStack {
            background
            if panel == .goodNight {
                Text("Good night.").font(.system(size: 54, weight: .semibold)).foregroundStyle(.white)
            } else {
                VStack(spacing: 0) {
                    clock.padding(.top, isCompact ? 50 : 90)
                    Spacer(minLength: 20)
                    switch panel {
                    case .note: LockCard { NotePanel(model: model) }
                    case .checkIn: LockCard { CheckInPanel(model: model) }
                    case .borrow, .emergency: LockCard { WaitPanel(model: model) }
                    default: if isMain { buttons.padding(.bottom, 110) }
                    }
                    if isCompact { Spacer(minLength: 20) }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: panel)
    }

    /// White text then has a contrast of 4.7 to 1 or more, also in front of a white wallpaper.
    private static let shade = 0.55

    private var background: some View {
        GeometryReader { area in
            ZStack {
                LinearGradient(colors: [Color(red: 0.10, green: 0.12, blue: 0.24), .black], startPoint: .top, endPoint: .bottom)
                if let wallpaper {
                    Image(nsImage: wallpaper).resizable().scaledToFill().frame(width: area.size.width, height: area.size.height).clipped()
                }
                Color.black.opacity(panel == .goodNight || contrast == .increased ? 0.75 : Self.shade)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private var clock: some View {
        VStack(spacing: 4) {
            Text(model.text.date(model.now)).font(.system(size: isCompact ? 16 : 24, weight: .medium))
            Text(model.text.clock(model.now))
                .font(.system(size: isCompact ? 48 : 112, weight: .semibold, design: .rounded))
                .monospacedDigit()
            if case .locked(let stage) = model.phase, let night = model.engine.state.openNight {
                Text(model.text.lockSentence(stage: stage, night: night, now: model.now))
                    .font(.title2)
                    .padding(.top, 10)
                if !isCompact { Text(model.text.cardLine(night, categories: model.engine.state.cards?.categories ?? [], now: model.now)).font(.title3) }
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.3), radius: 8)
        .accessibilityElement(children: .combine)
    }

    /// The user can still lose tomorrow's card.
    private var cardCost: String { model.engine.state.openNight?.canEarnCard == true ? " You also get no card tomorrow morning." : "" }

    /// Small, because borrowing is never the best choice.
    @ViewBuilder private var link: some View {
        if model.engine.borrowWaitSeconds != nil {
            textLink("Borrow \(model.engine.state.settings.blockMinutes) minutes",
                     "For each minute that you use, the Mac locks \(model.engine.state.settings.interestRate) minutes earlier on later nights.\(cardCost)", model.requestBorrow)
        } else if model.engine.lockScreenOptions?.canUseEmergency == true {
            textLink("Emergency unlock", "You wait 10 minutes first. The Mac then locks earlier on later nights, \(DebtRules.emergencyDebtMinutes) minutes in total.\(cardCost)", model.requestEmergency)
        }
    }

    private func textLink(_ title: String, _ cost: String, _ action: @escaping () -> Void) -> some View {
        VStack(spacing: 3) {
            Button(action: action) { Text(title).underline() }.buttonStyle(.plain)
            Text(cost).font(.caption)
        }
        .foregroundStyle(.white)
    }

    private var buttons: some View {
        VStack(spacing: 14) {
            if model.engine.lockScreenOptions?.canCheckIn == true {
                Button { model.openCheckIn() } label: { Label("Going to bed", systemImage: "bed.double.fill").foregroundStyle(.white) }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
            Button("Note for the morning", systemImage: "square.and.pencil") { model.lockPanel = .note }
                .buttonStyle(.glass)
            link.controlSize(.regular).padding(.top, 6)
        }
        .controlSize(.extraLarge)
    }
}

/// The surface behind the check-in and the note.
private struct LockCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(28)
            .frame(width: 480)
            .background(.regularMaterial, in: .rect(cornerRadius: 26))
            .shadow(color: .black.opacity(0.35), radius: 30, y: 12)
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
    }
}

struct NoteEditor: View {
    let model: AppModel
    var height: CGFloat = 120
    /// The check-in does not take the focus, because the Return key confirms it.
    var takesFocus = true
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            TextEditor(text: $text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: height)
                .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
                .accessibilityLabel("Note for the morning")
                .takesFocus($isFocused, if: takesFocus)
                .onKeyPress(keys: [.tab]) { press in // A note needs no tabs, and the keyboard must have a way out of the field.
                    let window = NSApp.keyWindow, field = window?.firstResponder
                    if press.modifiers.contains(.shift) { window?.selectPreviousKeyView(nil) } else { window?.selectNextKeyView(nil) }
                    // Without "Keyboard navigation" in System Settings, there is no other view. Return then goes to the main button.
                    if window?.firstResponder === field { window?.makeFirstResponder(nil) }
                    return .handled
                }
            if text.count > MorningNote.maximumLength - 100 {
                Text("\(MorningNote.maximumLength - text.count) characters left").font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { text = model.note }
        .onChange(of: text) {
            if text.count > MorningNote.maximumLength { text = String(text.prefix(MorningNote.maximumLength)) }
            model.note = text
        }
    }
}

private struct NotePanel: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Note for the morning").font(.title2.bold())
            Text("The app shows you this note tomorrow morning.").foregroundStyle(.secondary)
            NoteEditor(model: model, height: 180)
            HStack {
                Spacer()
                Button("Done") { model.lockPanel = .none }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)
            }
            .controlSize(.large)
        }
    }
}

struct CheckInPanel: View {
    let model: AppModel
    @State private var checked: Set<Int> = []

    private var items: [String] { model.engine.state.settings.checklist }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Going to bed").font(.title2.bold())
            Text("Confirm that you are going to bed now. The display then turns off." + (model.engine.lockScreenOptions?.isCheckInLate == false ? " You can also confirm tomorrow morning." : "")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                Text("Note for the morning").font(.headline)
                NoteEditor(model: model, height: 90, takesFocus: false)
            }
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Checklist").font(.headline)
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        Toggle(item, isOn: Binding(get: { checked.contains(index) },
                                                   set: { if $0 { checked.insert(index) } else { checked.remove(index) } }))
                            .toggleStyle(.checkbox)
                    }
                }
            }
            HStack {
                Button("Back") { model.lockPanel = .none }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("I'm going to bed now") { model.confirmCheckIn(checkedItems: checked.sorted().map { items[$0] }) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
    }
}
