import PoorRichardCore
import SwiftUI

/// The main window.
struct MainView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(AppModel.MainSection.allCases, selection: Binding(get: { model.mainSection }, set: { if let new = $0 { model.mainSection = new } })) {
                Label($0.rawValue, systemImage: Self.symbol($0))
            }
            .navigationSplitViewColumnWidth(170)
        } detail: {
            switch model.mainSection {
            case .nights: NightsView(model: model)
            case .statistics: StatisticsView(model: model)
            case .collection: CollectionView(model: model)
            case .notes: NotesView(model: model)
            }
        }
        .frame(minWidth: 820, minHeight: 630) // A month with 6 weeks fits.
    }

    private static func symbol(_ section: AppModel.MainSection) -> String {
        switch section {
        case .nights: "calendar"
        case .statistics: "chart.bar"
        case .collection: "rectangle.stack"
        case .notes: "square.and.pencil"
        }
    }
}

/// All morning notes, newest first.
struct NotesView: View {
    let model: AppModel
    @State private var search = ""

    private var notes: [MorningNote] {
        model.userData.noteBook.notes.reversed().filter { search.isEmpty || $0.text.localizedStandardContains(search) }
    }

    var body: some View {
        ScrollViewReader { scroll in
            List(notes, id: \.day) { note in
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.text.day(note.day)).font(.headline).foregroundStyle(note.day == model.selectedNote ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    Text(note.text).textSelection(.enabled)
                }
                .padding(.vertical, 6)
            }
            .onAppear { if let day = model.selectedNote { scroll.scrollTo(day, anchor: .top) } }
        }
        .overlay {
            if notes.isEmpty {
                if search.isEmpty {
                    ContentUnavailableView("No notes", systemImage: "square.and.pencil", description: Text("You can write a note for the morning during the wind-down and on the lock screen."))
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .searchable(text: $search, prompt: "Search notes")
        .navigationTitle("Notes")
        .onDisappear { model.selectedNote = nil }
    }
}
