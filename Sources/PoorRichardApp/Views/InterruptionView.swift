import PoorRichardCore
import SwiftUI

/// The full-screen pause and the typed prompt.
struct InterruptionView: View {
    let model: AppModel
    /// Only the main display shows the content.
    let isMain: Bool
    @State private var answer = ""
    @FocusState private var isFocused: Bool

    private var missing: Int { Restriction.minimumAnswerLength - answer.trimmingCharacters(in: .whitespacesAndNewlines).count }

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThickMaterial).ignoresSafeArea()
            if isMain {
                VStack(spacing: 20) {
                    switch model.interruption {
                    case .pause(let end): pause(until: end)
                    case .prompt: prompt
                    case nil: EmptyView()
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            }
        }
    }

    @ViewBuilder private func pause(until end: Date) -> some View {
        Image(systemName: "pause.circle").font(.system(size: 52, weight: .light)).foregroundStyle(.secondary).accessibilityHidden(true)
        Text("Pause").font(.largeTitle.bold())
        Text("Look away from the display and rest your eyes.").foregroundStyle(.secondary)
        Text(model.text.timer(from: model.now, to: end))
            .font(.title.monospacedDigit())
            .accessibilityLabel("The pause ends in \(model.text.timer(from: model.now, to: end))")
        status
    }

    @ViewBuilder private var prompt: some View {
        Text("Why are you still using the Mac?").font(.largeTitle.bold())
        status
        TextField("Answer", text: $answer, prompt: Text("What are you doing now?"))
            .textFieldStyle(.roundedBorder)
            .controlSize(.large)
            .labelsHidden()
            .takesFocus($isFocused)
        Text(missing > 0 ? "\(missing) more characters" : " ").font(.caption).foregroundStyle(.secondary)
        Button("Continue") { model.answerPrompt(answer) }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(missing > 0)
    }

    private var status: some View {
        Text(model.text.timeLeft(now: model.now, lockTime: model.engine.tonight.lockTime, session: model.activeSession)).foregroundStyle(.secondary)
    }
}

/// The last minute before the lock, in the corner of the screen.
struct LockCountdownView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("The Mac locks soon", systemImage: "lock").font(.headline)
                Spacer()
                Text(model.text.timer(from: model.now, to: model.engine.tonight.lockTime)).font(.title2.monospacedDigit().weight(.semibold))
            }
            .accessibilityElement(children: .combine)
            Text("Save your work now.").font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// The save-work prompt in the corner of the screen.
struct SaveWorkView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Save your work", systemImage: "square.and.arrow.down").font(.headline)
            Text(model.text.timeLeft(now: model.now, lockTime: model.engine.tonight.lockTime, session: nil))
                .font(.callout).foregroundStyle(.secondary)
            Button { model.closeSaveNotice() } label: { Text("OK").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
        }
    }
}
