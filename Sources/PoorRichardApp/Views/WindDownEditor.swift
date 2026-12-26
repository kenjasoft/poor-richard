import AppKit
import PoorRichardCore
import SwiftUI
import UniformTypeIdentifiers

/// The preset, the timeline with an inspector for the selected step, and the lists of sites and apps.
struct WindDownEditor: View {
    let model: AppModel
    @Binding var draft: RuleSettings
    @Binding var selection: WindDownStep.Key?

    private var preset: WindDownPreset? { WindDownPreset(draft) }
    private func uses(_ restrictions: [Restriction]) -> Bool { draft.windDownSteps.contains { restrictions.contains($0.restriction) } }

    var body: some View {
        SwiftUI.Section {
            Picker("Preset", selection: Binding(get: { preset }, set: { new in
                new?.apply(to: &draft)
                selection = nil
            })) {
                ForEach(WindDownPreset.allCases, id: \.self) { Text(model.text.name($0)).tag(Optional($0)) }
                if preset == nil { Text("Custom").tag(WindDownPreset?.none) }
            }
            Stepper("Starts \(draft.windDownMinutes) minutes before lock time", value: $draft.windDownMinutes, in: RuleSettings.windDownRange, step: 15)
        } header: { Text("Wind-down") } footer: {
            Text("Debt moves the wind-down and all steps earlier, together with the lock time.")
        }
        .onChange(of: draft.windDownMinutes) { _, longest in
            guard draft.windDownSteps.contains(where: { $0.minutesBefore > longest }) else { return }
            draft.windDownSteps.limit(to: longest)
            selection = nil
        }
        SwiftUI.Section {
            if !draft.windDownSteps.isEmpty { TimelineView(model: model, draft: $draft, selection: $selection) }
            Menu("Add a step") {
                ForEach(Restriction.Category.allCases, id: \.self) { category in
                    SwiftUI.Section(model.text.name(category)) {
                        ForEach(Restriction.allCases.filter { $0.category == category }, id: \.self) { restriction in
                            Button(model.text.name(restriction), systemImage: model.text.symbol(restriction)) { add(restriction) }
                                .disabled(draft.windDownSteps.freeStart(for: restriction, windDown: draft.windDownMinutes) == nil)
                        }
                    }
                }
            }
            .fixedSize()
        } header: { Text("Timeline") } footer: {
            Text("Drag a step to change its start. It stays active until wake time, also during borrowed time. A later step of the same type replaces it.")
        }
        if let key = selection, let index = draft.windDownSteps.firstIndex(where: { $0.key == key }) { inspector(draft.windDownSteps[index], index) }
        if uses([.blockSites]) {
            SwiftUI.Section("Blocked sites") {
                ForEach(SiteGroup.allCases, id: \.self) { group in
                    Toggle(model.text.name(group), isOn: Binding(get: { draft.siteGroups.contains(group) },
                                                                 set: { if $0 { draft.siteGroups.insert(group) } else { draft.siteGroups.remove(group) } }))
                }
                SiteList(sites: $draft.blockedSites)
            }
        }
        if uses([.allowSites]) {
            SwiftUI.Section {
                SiteList(sites: $draft.allowedSites)
            } header: { Text("Allowed sites") } footer: { Text("Some sites need more than one address. If a page has no pictures, add the address of its pictures.") }
        }
        if uses(Restriction.allCases.filter(\.usesAppList)) {
            SwiftUI.Section {
                AppList(apps: $draft.limitedApps)
            } header: { Text("Selected apps") } footer: {
                Text("\u{201C}Block apps\u{201D}, \u{201C}App time limit\u{201D}, and \u{201C}Quit apps\u{201D} have an effect only on these apps.")
            }
        }
    }

    private func inspector(_ step: WindDownStep, _ index: Int) -> some View {
        SwiftUI.Section {
            if step.restriction.levels.count > 1 {
                Picker("Level", selection: Binding(get: { step.level }, set: { draft.windDownSteps[index].level = $0 })) {
                    ForEach(step.restriction.levels, id: \.self) { Text(model.text.level($0, of: step.restriction)).tag($0) }
                }
            }
            LabeledContent(model.text.start(step, lockTime: draft.lockTime)) {
                HStack {
                    // A stepper with a visible label fills the full row of a grouped form.
                    Text("\(step.minutesBefore) min before").monospacedDigit().accessibilityHidden(true)
                    Stepper("Start", onIncrement: { move(step, 5) }, onDecrement: { move(step, -5) })
                        .labelsHidden()
                        .accessibilityValue("\(step.minutesBefore) minutes before lock time")
                }
            }
            Button("Remove step", role: .destructive) {
                draft.windDownSteps.remove(at: index)
                selection = nil
            }
        } header: { Label(model.text.name(step.restriction), systemImage: model.text.symbol(step.restriction)) } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.text.explanation(step.restriction))
                if !model.isAvailable(step.restriction) {
                    Label(Self.problem(step.restriction), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
        }
    }

    static func problem(_ restriction: Restriction) -> String {
        restriction == .scrollSpeed ? "Allow the Accessibility permission in Protection. Without it, this step has no effect." : "Not available on this Mac now."
    }

    private func move(_ step: WindDownStep, _ change: Int) {
        selection = draft.windDownSteps.move(step.key, to: step.minutesBefore + change, windDown: draft.windDownMinutes)
    }

    private func add(_ restriction: Restriction) {
        guard let start = draft.windDownSteps.freeStart(for: restriction, windDown: draft.windDownMinutes) else { return }
        let step = WindDownStep(restriction, minutesBefore: start)
        draft.windDownSteps.append(step)
        selection = step.key
    }
}

// MARK: Timeline

/// One track for each restriction. The left end is the start of the wind-down, and the right end is the lock time.
private struct TimelineView: View {
    let model: AppModel
    @Binding var draft: RuleSettings
    @Binding var selection: WindDownStep.Key?
    @FocusState private var focus: Int?

    private static let nameWidth = 150.0, trackHeight = 26.0
    private var length: Int { draft.windDownMinutes }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Color.clear.frame(width: Self.nameWidth, height: 1)
                axis
            }
            ForEach(Restriction.allCases.filter { restriction in draft.windDownSteps.contains { $0.restriction == restriction } }, id: \.self) { restriction in
                HStack(spacing: 8) {
                    name(restriction)
                    GeometryReader { area in track(restriction, width: area.size.width) }.frame(height: Self.trackHeight)
                }
            }
        }
        .padding(.vertical, 4)
        .onChange(of: focus) { _, index in if let index, draft.windDownSteps.indices.contains(index) { selection = draft.windDownSteps[index].key } }
    }

    private func name(_ restriction: Restriction) -> some View {
        let isAvailable = model.isAvailable(restriction)
        return HStack(spacing: 6) {
            Image(systemName: isAvailable ? model.text.symbol(restriction) : "exclamationmark.triangle").frame(width: 18).foregroundStyle(isAvailable ? Color.secondary : .orange)
            Text(model.text.name(restriction)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(width: Self.nameWidth)
        .help(isAvailable ? model.text.explanation(restriction) : WindDownEditor.problem(restriction))
        .accessibilityHidden(true) // Each step has the full text.
    }

    /// The times of day.
    private var axis: some View {
        GeometryReader { area in
            ForEach(ticks, id: \.self) { minutes in
                Text(minutes == 0 ? "Lock" : model.text.time(minutesBefore: minutes, lockTime: draft.lockTime))
                    .font(.caption2).foregroundStyle(.secondary).fixedSize()
                    .position(x: min(x(minutes, area.size.width), area.size.width - 10), y: 7) // "Lock" must not be cut at the edge.
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }

    private var ticks: [Int] { Array(stride(from: 0, through: length, by: length > 120 ? 60 : 30)) }

    private func x(_ minutes: Int, _ width: Double) -> Double { width * (1 - Double(minutes) / Double(length)) }

    private func track(_ restriction: Restriction, width: Double) -> some View {
        let steps = draft.windDownSteps.enumerated().filter { $0.element.restriction == restriction }.sorted { $0.element.minutesBefore > $1.element.minutesBefore }
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5))
            ForEach(ticks, id: \.self) { Rectangle().fill(.quaternary).frame(width: 1).offset(x: x($0, width)) }
            // The position in the array stays the same during a move, so the drag and the keyboard focus also stay.
            ForEach(steps, id: \.offset) { index, step in
                let next = steps.first { $0.element.minutesBefore < step.minutesBefore }?.element.minutesBefore ?? 0
                bar(step, index, width: width * Double(step.minutesBefore - next) / Double(length)).offset(x: x(step.minutesBefore, width))
            }
        }
        .contentShape(.rect)
        .gesture(drag(steps.map(\.element), width))
    }

    private func bar(_ step: WindDownStep, _ index: Int, width: Double) -> some View {
        let isSelected = selection == step.key
        let levels = step.restriction.levels, strength = levels.count > 1 ? Double(levels.firstIndex(of: step.level) ?? 0) / Double(levels.count - 1) : 0.5
        return RoundedRectangle(cornerRadius: 6)
            .fill(Color.accentColor.opacity(0.25 + 0.45 * strength))
            .strokeBorder(isSelected ? Color.primary : .accentColor, lineWidth: isSelected ? 2 : 1)
            .overlay(alignment: .leading) {
                HStack(spacing: 5) {
                    Capsule().fill(isSelected ? Color.primary : .accentColor).frame(width: 3, height: 14)
                    if levels.count > 1, width > 30 { Text(model.text.shortLevel(step.level, of: step.restriction)).font(.caption).lineLimit(1) }
                }
                .padding(.leading, 5)
            }
            .frame(width: max(width, 12), height: Self.trackHeight)
            .clipped()
            .focusable()
            .focused($focus, equals: index)
            .focusEffectDisabled() // The selection already shows the focus.
            .onKeyPress(.leftArrow) { move(step, 5) }
            .onKeyPress(.rightArrow) { move(step, -5) }
            // The Delete key of a Mac sends 7F and not the character of `KeyEquivalent.delete`. F728 is the forward delete key.
            .onKeyPress(characters: CharacterSet(charactersIn: "\u{7F}\u{8}\u{F728}")) { _ in
                draft.windDownSteps.removeAll { $0.key == step.key }
                selection = nil
                return .handled
            }
            .accessibilityElement()
            .accessibilityLabel(model.text.name(step.restriction) + (levels.count > 1 ? ", " + model.text.level(step.level, of: step.restriction) : ""))
            .accessibilityValue("\(model.text.start(step, lockTime: draft.lockTime)), \(step.minutesBefore) minutes before lock time")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { selection = step.key }
            .accessibilityAdjustableAction { _ = move(step, $0 == .increment ? 5 : -5) }
    }

    private func move(_ step: WindDownStep, _ change: Int) -> KeyPress.Result {
        selection = draft.windDownSteps.move(step.key, to: step.minutesBefore + change, windDown: length)
        return .handled
    }

    // MARK: Drag

    private struct Drag { var key: WindDownStep.Key; var start: Int }
    @State private var dragged: Drag?

    private func drag(_ steps: [WindDownStep], _ width: Double) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragged == nil {
                    // The bar at the pointer. Each bar begins at its step, so this is the last step that begins before the pointer.
                    guard let step = steps.last(where: { x($0.minutesBefore, width) <= value.startLocation.x + 4 }) else { return selection = nil }
                    dragged = Drag(key: step.key, start: step.minutesBefore)
                    selection = step.key
                    focus = draft.windDownSteps.firstIndex { $0.key == step.key }
                }
                guard let drag = dragged, abs(value.translation.width) > 2 else { return }
                let key = draft.windDownSteps.move(drag.key, to: drag.start - Int((value.translation.width / width * Double(length)).rounded()), windDown: length)
                dragged?.key = key
                selection = key
            }
            .onEnded { _ in dragged = nil }
    }
}

// MARK: Lists

private struct SiteList: View {
    @Binding var sites: [String]
    @State private var newSite = ""
    @State private var isWrong = false

    private var isFull: Bool { sites.count >= RuleSettings.maximumListItems }

    var body: some View {
        ForEach(sites, id: \.self) { site in
            HStack {
                Text(site)
                Spacer()
                RemoveButton(name: site) { sites.removeAll { $0 == site } }
            }
        }
        HStack {
            TextField("New site", text: $newSite, prompt: Text("example.com")).labelsHidden().onSubmit(add)
            Button("Add", action: add).disabled(newSite.isEmpty || isFull)
        }
        .onChange(of: newSite) { isWrong = false }
        if isWrong { Label("This is not a valid address.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
    }

    private func add() {
        guard !newSite.isEmpty, !isFull else { return }
        guard let site = Sites.normalized(newSite) else { return isWrong = true }
        if !sites.contains(site) { sites.append(site) }
        newSite = ""
    }
}

private struct AppList: View {
    @Binding var apps: [String]

    var body: some View {
        ForEach(apps, id: \.self) { app in
            HStack {
                if let icon = WorkspaceApps.icon(app) { Image(nsImage: icon).resizable().frame(width: 20, height: 20).accessibilityHidden(true) }
                Text(WorkspaceApps.name(app))
                Spacer()
                RemoveButton(name: WorkspaceApps.name(app)) { apps.removeAll { $0 == app } }
            }
        }
        Button("Add apps…", action: add).disabled(apps.count >= RuleSettings.maximumListItems)
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.directoryURL = .applicationDirectory
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier, WorkspaceApps.canLimit(id, path: url.path), !apps.contains(id) else { continue }
            apps.append(id)
        }
    }
}

private struct RemoveButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button("Remove \(name)", systemImage: "minus.circle", role: .destructive, action: action).labelStyle(.iconOnly).buttonStyle(.borderless)
    }
}
