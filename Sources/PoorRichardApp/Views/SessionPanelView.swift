import SwiftUI

/// The remaining time and the two actions. The floating panel and the menu bar popover use this view.
struct SessionPanelView: View {
    let model: AppModel

    var body: some View {
        if let session = model.activeSession {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(session.isEmergency ? "Emergency unlock" : "Borrowed time", systemImage: session.isEmergency ? "exclamationmark.circle" : "hourglass")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(model.text.timer(from: model.now, to: session.end)).font(.title2.monospacedDigit().weight(.semibold))
                }
                .accessibilityElement(children: .combine)
                HStack {
                    Button("End now") { model.endSession() }
                    if model.engine.state.openNight?.checkIn == nil {
                        Button("Going to bed") { model.endSessionAndGoToBed() }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }
}
