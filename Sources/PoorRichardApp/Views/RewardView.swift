import PoorRichardContent
import PoorRichardCore
import SwiftUI

/// The user selects a category and sees the card. On a bonus morning, a second selection follows.
struct RewardView: View {
    let model: AppModel
    let night: NightRecord
    let done: () -> Void
    /// The card that the user sees now.
    @State private var shown: String?

    init(model: AppModel, night: NightRecord, done: @escaping () -> Void) {
        self.model = model
        self.night = night
        self.done = done
        // After a restart of the app, the user sees the selected card again.
        _shown = State(initialValue: night.cardChoices.isEmpty ? night.bonusCardID ?? night.cardID : nil)
    }

    private var isBonus: Bool { night.cardID != nil }

    var body: some View {
        if let card = shown.flatMap(model.deck.library.card) {
            CardView(card: card, library: model.deck.library, text: model.text)
            HStack {
                Label("In your collection", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                if night.cardChoices.isEmpty {
                    PanelButton("Done", action: done)
                } else {
                    PanelButton("Choose a second card") { shown = nil }
                }
            }
        } else {
            Label(isBonus ? "A second card" : "Your card", systemImage: "rectangle.stack").font(.title2.bold())
            Text(isBonus ? "Today you get one more card. Choose a topic." : "Last night was successful. Choose a topic to read about.").font(.title3).foregroundStyle(.secondary)
            Spacer()
            HStack(spacing: 14) { ForEach(night.cardChoices, id: \.self, content: tile) }.frame(maxWidth: .infinity)
            Spacer()
            HStack {
                Text("You can also choose later. Open Poor Richard, and then Collection.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Later", action: done).controlSize(.large)
            }
        }
    }

    @ViewBuilder private func tile(_ id: String) -> some View {
        if let category = CardCategory(cardID: id) {
            Button {
                model.selectCard(id)
                shown = id
            } label: {
                VStack(spacing: 14) {
                    Image(systemName: model.text.symbol(category)).font(.system(size: 38)).foregroundStyle(.tint).frame(height: 46)
                    Text(model.text.name(category)).font(.headline).multilineTextAlignment(.center).frame(height: 40, alignment: .top)
                }
                .padding(12)
                .frame(maxWidth: 158, minHeight: 170)
                .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 16))
                .contentShape(.rect(cornerRadius: 16))
            }
            .buttonStyle(.plain)
        }
    }
}

/// The complete card: the picture or the chess board, the text, and the sources.
struct CardView: View {
    let card: Card
    let library: CardLibrary
    let text: Phrases
    /// The collection shows a chess card with its solution.
    var isOpen = false
    @State private var isSolved = false

    private var showsText: Bool { card.puzzle == nil || isOpen || isSolved }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let puzzle = card.puzzle { ChessBoardView(puzzle: puzzle, isSolved: $isSolved).frame(maxWidth: .infinity) }
                if let picture = card.picture { CardPicture(url: library.file(of: picture)).frame(maxWidth: .infinity, maxHeight: 330) }
                if showsText {
                    Label(text.name(card.category), systemImage: text.symbol(card.category)).font(.callout).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(card.title).font(.title2.bold())
                        if let subtitle = card.subtitle { Text(subtitle).foregroundStyle(.secondary) }
                    }
                    Text(card.text).font(.title3).lineSpacing(3)
                    if let link = card.readMore { Link("Read more", destination: link) }
                }
                Divider()
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(card.credits.enumerated()), id: \.offset) { _, credit in CreditLine(credit: credit) }
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// The source, the author, and the license of a text or a picture.
struct CreditLine: View {
    let credit: Credit

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if let source = credit.source { Link(credit.text + ",", destination: source) } else { Text(credit.text + ",") }
            if let license = credit.license.url { Link(credit.license.name, destination: license).fixedSize() } else { Text(credit.license.name).fixedSize() }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .tint(.secondary)
        .multilineTextAlignment(.leading)
    }
}

/// Loads a picture in the background, at the size of the view.
struct CardPicture: View {
    let url: URL
    var side = 1_200
    var fills = false
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: fills ? .fill : .fit).clipShape(.rect(cornerRadius: fills ? 0 : 10))
            } else { Color.clear.frame(minHeight: 120) }
        }
        .task(id: url) { image = await Self.load(url, side: side) }
    }

    @concurrent private static func load(_ url: URL, side: Int) async -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap {
            CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
        }
    }
}
