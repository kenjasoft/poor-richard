import Foundation
import Observation
import PoorRichardCore
import PoorRichardStore

/// The restrictions for other apps: block, launch delay, session limit, quit with a warning, and single-app mode.
@MainActor @Observable public final class AppLimits {
    /// An app that opens after the launch delay.
    struct Wait: Equatable, Identifiable {
        var id: String
        var name: String
        var end: Date
    }

    enum Notice: Equatable {
        /// The user cannot open this app now.
        case blocked(String)
        /// The user used all minutes of this app.
        case timeUsed(String)
        /// These apps quit at this time.
        case closing([String], Date)
    }

    private(set) var waits: [Wait] = []
    private(set) var notice: Notice?
    /// A window must open, change, or close before the next second.
    @ObservationIgnored var onChange: () -> Void = {}

    @ObservationIgnored private let apps: any AppControlling
    @ObservationIgnored private var levels: [Restriction: Int] = [:]
    @ObservationIgnored private var selected: Set<String> = []
    @ObservationIgnored private var now = Date.distantPast
    @ObservationIgnored private var noticeEnd: Date?
    /// Apps that this class opens, with the time of the attempt. Their start is not a new launch by the user.
    @ObservationIgnored private var opening: [String: Date] = [:]
    @ObservationIgnored private var seconds: [String: Double] = [:]
    @ObservationIgnored private var night: SleepDay?
    @ObservationIgnored private var warned: Set<String> = []
    /// The next time that an app gets a request to quit, if it is still open.
    @ObservationIgnored private var nextRequest: [String: Date] = [:]
    @ObservationIgnored private var quitTime: Date?
    @ObservationIgnored private var nextQuitNotice = Date.distantPast
    /// The apps that this class hid. An app that the user hid is not in it.
    @ObservationIgnored private(set) var hidden: Set<String>

    private static let noticeSeconds = 10.0
    /// The time for the save dialog of an app before the next request.
    private static let retrySeconds = 60.0

    init(apps: any AppControlling, use: UserData.AppUse?, hidden: Set<String>) {
        self.apps = apps
        self.hidden = hidden
        night = use?.night
        seconds = use?.minutes.mapValues { Double($0 * 60) } ?? [:]
        apps.onLaunch = { [unowned self] in launched($0) }
        apps.onActivate = { [unowned self] in activated($0) }
    }

    /// The use of the selected apps in this night. The app saves it, so a restart does not give new minutes.
    var use: UserData.AppUse? { night.map { UserData.AppUse(night: $0, minutes: seconds.mapValues { Int($0 / 60) }.filter { $0.value > 0 }) } }

    /// Call this each second.
    /// - Parameter isPresent: the user sees the desktop and not the lock screen.
    func update(_ levels: [Restriction: Int], selected: [String], night: SleepDay, now: Date, isPresent: Bool) {
        let elapsed = now.timeIntervalSince(self.now)
        let isNewSingleApp = levels[.singleApp] != nil && self.levels[.singleApp] == nil
        self.levels = levels
        self.selected = Set(selected)
        self.now = now
        if self.night != night {
            self.night = night
            seconds = [:]
            warned = []
            nextRequest = [:]
        }
        if let end = noticeEnd, now >= end { show(nil) }
        openAfterWait()
        // A longer time is a sleep of the Mac.
        limitSessions(elapsed: isPresent && (0...60).contains(elapsed) ? elapsed : 0)
        quitSelected(isPresent)
        if levels[.singleApp] == nil {
            showHidden()
        } else if isNewSingleApp, let front = apps.front { hideOthers(front) }
    }

    func closeNotice() { show(nil) }

    func cancelWait(_ id: String) {
        waits.removeAll { $0.id == id }
        onChange()
    }

    private func show(_ new: Notice?) {
        notice = new
        noticeEnd = switch new {
        case .closing(_, let end): end
        case nil: nil
        default: now.addingTimeInterval(Self.noticeSeconds)
        }
        onChange()
    }

    // MARK: Launches

    private func launched(_ app: AppInfo) {
        if let reason = refusal(app.id, app.name) {
            apps.quitNewApp(app)
            show(reason)
        } else if opening.removeValue(forKey: app.id) == nil, let delay = levels[.launchDelay] {
            apps.quitNewApp(app)
            guard !waits.contains(where: { $0.id == app.id }) else { return }
            waits.append(Wait(id: app.id, name: app.name, end: now.addingTimeInterval(Double(delay))))
            onChange()
        }
    }

    private func refusal(_ id: String, _ name: String) -> Notice? {
        guard selected.contains(id) else { return nil }
        if levels[.blockApps] != nil { return .blocked(name) }
        if let limit = levels[.sessionLimit], seconds[id, default: 0] >= Double(limit * 60) { return .timeUsed(name) }
        return nil
    }

    private func openAfterWait() {
        opening = opening.filter { now.timeIntervalSince($0.value) < 60 } // It did not start.
        let ready = waits.filter { $0.end <= now || levels[.launchDelay] == nil }
        guard !ready.isEmpty else { return }
        waits.removeAll(where: ready.contains)
        onChange()
        for wait in ready {
            if let reason = refusal(wait.id, wait.name) { show(reason); continue } // The restriction started during the wait.
            opening[wait.id] = now
            apps.open(wait.id)
        }
    }

    // MARK: Session limit

    private func limitSessions(elapsed: Double) {
        guard let limit = levels[.sessionLimit] else { return }
        let front = apps.front
        if let front, selected.contains(front.id) { seconds[front.id, default: 0] += elapsed }
        for app in apps.running where selected.contains(app.id) {
            let left = Double(limit * 60) - seconds[app.id, default: 0]
            if left <= 0 {
                guard now >= nextRequest[app.id] ?? .distantPast else { continue }
                nextRequest[app.id] = now.addingTimeInterval(Self.retrySeconds)
                apps.quit(app)
                show(.timeUsed(app.name))
            } else if left <= 60, app.id == front?.id, warned.insert(app.id).inserted {
                show(.closing([app.name], now.addingTimeInterval(left)))
            }
        }
    }

    // MARK: Quit with a warning

    private func quitSelected(_ isPresent: Bool) {
        guard levels[.quitApps] != nil else { return quitTime = nil }
        let open = apps.running.filter { selected.contains($0.id) }
        if let time = quitTime {
            guard now >= time else { return }
            open.forEach(apps.quit)
            quitTime = nil
            nextQuitNotice = now.addingTimeInterval(Self.retrySeconds)
        } else if isPresent, !open.isEmpty, now >= nextQuitNotice { // Also for an app that the user opened again.
            let time = now.addingTimeInterval(Restriction.quitNoticeSeconds)
            quitTime = time
            show(.closing(open.map(\.name), time))
        }
    }

    // MARK: Single-app mode

    private func activated(_ app: AppInfo) { if levels[.singleApp] != nil { hideOthers(app) } }

    private func hideOthers(_ front: AppInfo) {
        hidden.remove(front.id)
        for app in apps.running where app.id != front.id && apps.hide(app) { hidden.insert(app.id) }
    }

    /// Also call this before the end of the app.
    func showHidden() {
        guard !hidden.isEmpty else { return }
        apps.running.filter { hidden.contains($0.id) }.forEach(apps.unhide)
        hidden = []
    }
}
