import PoorRichardContent
import PoorRichardCore
import SwiftUI

/// All cards of the user, newest first.
struct CollectionView: View {
    let model: AppModel
    @State private var filter: CardCategory?
    @State private var opened: CardLibrary.Collected?
    @State private var showsReward = false

    private var cards: [CardLibrary.Collected] {
        model.deck.library.collection.reversed().filter { filter == nil || $0.card.category == filter }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if model.openReward != nil {
                    HStack {
                        Label("You can choose a new card.", systemImage: "rectangle.stack.badge.plus").font(.headline)
                        Spacer()
                        Button("Choose a card") { showsReward = true }.buttonStyle(.borderedProminent)
                    }
                    .padding(14)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 16)], spacing: 16) {
                    ForEach(cards) { item in
                        Button { opened = item } label: { CardTile(card: item.card, library: model.deck.library, text: model.text) }.buttonStyle(.plain)
                    }
                }
            }
            .padding(20)
        }
        .overlay {
            if cards.isEmpty, model.openReward == nil {
                ContentUnavailableView("No cards", systemImage: "rectangle.stack", description: Text(filter == nil ? "After a successful night, you choose a card in the morning. The app keeps it here." : "You have no cards about this topic."))
            }
        }
        .toolbar {
            Picker("Topic", selection: $filter) {
                Text("All topics").tag(CardCategory?.none)
                Divider()
                ForEach(CardCategory.allCases, id: \.self) { Text(model.text.name($0)).tag(CardCategory?.some($0)) }
            }
        }
        .navigationTitle("Collection")
        .sheet(item: $opened) { item in
            CardSheet { opened = nil } content: {
                CardView(card: item.card, library: model.deck.library, text: model.text, isOpen: true)
            } footer: {
                Text("From the night of \(model.text.day(item.night))").foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $showsReward) { RewardSheet(model: model) { showsReward = false } }
        .onAppear(perform: openSelected)
        .onChange(of: model.selectedCard) { openSelected() }
    }

    /// The Nights calendar can open a card here.
    private func openSelected() {
        guard let id = model.selectedCard else { return }
        filter = nil
        opened = model.deck.library.collection.first { $0.id == id }
        model.selectedCard = nil
    }
}

/// The selection that the user did not make in the morning panel.
private struct RewardSheet: View {
    let model: AppModel
    let done: () -> Void
    @State private var day: SleepDay?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let night = (day.flatMap(model.engine.state.night) ?? model.openReward) { RewardView(model: model, night: night, done: done) }
        }
        .padding(28)
        .frame(width: 560, height: 640)
        .onAppear { day = model.openReward?.day } // The night stays here after the selection.
    }
}

private struct CardSheet<Content: View, Footer: View>: View {
    let done: () -> Void
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            content
            HStack {
                footer
                PanelButton("Done", action: done)
            }
        }
        .padding(28)
        .frame(width: 560, height: 640)
    }
}

/// A small card for the grid.
struct CardTile: View {
    let card: Card
    let library: CardLibrary
    let text: Phrases

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 120).overlay {
                if let picture = card.picture {
                    CardPicture(url: library.file(of: picture), side: 480, fills: true)
                } else {
                    Rectangle().fill(.quaternary).overlay { Image(systemName: text.symbol(card.category)).font(.system(size: 40)).foregroundStyle(.tint) }
                }
            }
            .clipped()
            VStack(alignment: .leading, spacing: 3) {
                Text(card.title).font(.headline).lineLimit(2, reservesSpace: true)
                Text(text.name(card.category)).font(.caption).foregroundStyle(.secondary)
            }
            .padding(10)
        }
        .background(.quaternary.opacity(0.5))
        .clipShape(.rect(cornerRadius: 12))
        .contentShape(.rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
