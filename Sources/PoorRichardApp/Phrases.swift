import Foundation
import PoorRichardCore

/// All sentences that contain times or results. The style is short, calm, and direct.
public struct Phrases {
    public var timeZone: TimeZone
    public var locale = Locale.autoupdatingCurrent

    public init(timeZone: TimeZone, locale: Locale = .autoupdatingCurrent) {
        self.timeZone = timeZone
        self.locale = locale
    }

    public func clock(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    public func date(_ date: Date) -> String {
        var style = Date.FormatStyle(locale: locale).weekday(.wide).month(.wide).day()
        style.timeZone = timeZone
        return date.formatted(style)
    }

    /// Hours and minutes until a moment, rounded up. Example: "0:42".
    public func countdown(from now: Date, to end: Date) -> String {
        let minutes = max(0, Int((end.timeIntervalSince(now) / 60).rounded(.up)))
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    func minutes(_ count: Int) -> String { count == 1 ? "1 minute" : "\(count) minutes" }

    /// The one sentence on the lock screen.
    public func lockSentence(stage: LockStage, night: NightRecord, now: Date) -> String {
        let bedtime = clock(night.schedule.bedtime)
        switch stage {
        case .early, .beforeBedtime: return "Bedtime is \(bedtime)."
        case .beforeBedtimeOnShiftNight:
            return "The Mac locked \(minutes(night.schedule.shiftMinutes)) earlier, because you owed time. Bedtime is \(bedtime)."
        case .afterBedtime: return now > night.schedule.bedtime ? "Bedtime was \(bedtime). If you go to bed now, it counts as late." : "Bedtime is now."
        case .checkedIn: return "Good night. You confirmed at \(clock(night.checkIn?.time ?? now)) that you are going to bed."
        }
    }

    public func checkInResult(_ night: NightRecord) -> String {
        if night.status.isAway { return "The Mac was off or asleep." }
        guard let checkIn = night.checkIn else {
            let bedtime = clock(night.schedule.bedtime)
            return switch night.morningAnswer {
            case true?: "In bed by \(bedtime) — confirmed in the morning"
            case false?: "In bed after \(bedtime) — confirmed in the morning"
            case nil: "You did not confirm that you went to bed"
            }
        }
        switch night.status.bed {
        case .late(let late?): return "Went to bed at \(clock(checkIn.time)) — \(minutes(late)) late"
        default: return "In bed by \(clock(checkIn.time)) — on time"
        }
    }

    public func wakes(_ night: NightRecord) -> String? {
        let times = night.wakesAfterCheckIn.map(clock)
        guard !times.isEmpty else { return nil }
        return "The Mac was used again at \(times.formatted(.list(type: .and).locale(locale)))"
    }

    public func problem(_ problem: RuleSettings.Problem) -> String {
        switch problem {
        case .windDownLength: "The wind-down before lock time must be 30 to 240 minutes."
        case .bedtimeNotAfterLockTime: "Bedtime must be 15 minutes to 3 hours after lock time."
        case .wakeTimeNotAfterBedtime: "Wake time must be after bedtime."
        case .wakeTimeAfterNoon: "Wake time must be before noon."
        case .morningWindowBeforeWakeTime: "The settings must open at wake time or later."
        case .morningWindowEmptyOrAfterNoon: "The settings must close after they open, and not after noon."
        case .blockLength: "You can borrow 5 to 30 minutes at a time."
        case .interestRate: "Each borrowed minute must cost 2 to 5 minutes."
        case .repaymentLimit: "The Mac must lock at most 30 to 120 minutes earlier each night."
        case .nightStartsBeforeNoon: "This lock time is too early. If you owe time, the wind-down would start before noon."
        case .tooManyChecklistItems: "The checklist can have 8 items at most."
        case .emptyChecklistItem: "A checklist item cannot be empty."
        case .tooFewCategories: "At least 3 topics must stay on."
        case .noWisdomText: "At least 1 wisdom text must stay on."
        case .duplicateStep: "Two steps of the same type cannot start at the same time."
        case .invalidStep: "A wind-down step has a value that is not possible."
        case .invalidSite: "A site in a list is not a valid address."
        case .listTooLong: "A list can have \(RuleSettings.maximumListItems) items at most."
        }
    }

    /// Minutes and seconds until a moment. Example: "14:05".
    public func timer(from now: Date, to end: Date) -> String {
        let seconds = max(0, Int(end.timeIntervalSince(now).rounded(.up)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    public func day(_ day: SleepDay) -> String { date(day.date(at: ClockTime(12), in: timeZone)) }

    public func month(_ month: MonthGrid) -> String {
        var style = Date.FormatStyle(locale: locale).month(.wide).year()
        style.timeZone = timeZone
        return SleepDay(year: month.year, month: month.month, day: 1).date(at: ClockTime(12), in: timeZone).formatted(style)
    }

    public func summary(_ month: MonthSummary) -> String {
        let parts: [(Int, String)] = [
            (month.clean, "successful"), (month.borrowed, "with borrowed time"), (month.emergency, "with an emergency unlock"), (month.lateToBed, "late to bed"),
            (month.noCheckIn, "not confirmed"), (month.away, "without the Mac"),
        ]
        let text = parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: " · ")
        return text.isEmpty ? "No finished nights" : text
    }

    // MARK: Wind-down

    func name(_ restriction: Restriction) -> String {
        switch restriction {
        case .grayscale: "Grayscale"
        case .brightness: "Brightness limit"
        case .warmth: "Warm colors"
        case .vignette: "Dark edges"
        case .refreshRate: "Lower refresh rate"
        case .networkSpeed: "Slow network"
        case .networkDelay: "Slow page start"
        case .blockSites: "Block sites"
        case .allowSites: "Only allowed sites"
        case .disconnect: "No network"
        case .blockApps: "Block apps"
        case .launchDelay: "Wait to open apps"
        case .sessionLimit: "App time limit"
        case .quitApps: "Quit apps"
        case .singleApp: "One app at a time"
        case .volume: "Volume limit"
        case .scrollSpeed: "Slower scrolling"
        case .typedPrompt: "Typed question"
        case .pause: "Full-screen pause"
        case .saveWork: "Save reminder"
        }
    }

    func symbol(_ restriction: Restriction) -> String {
        switch restriction {
        case .grayscale: "circle.lefthalf.filled"
        case .brightness: "sun.min"
        case .warmth: "thermometer.sun"
        case .vignette: "circle.dashed.inset.filled"
        case .refreshRate: "display"
        case .networkSpeed: "tortoise"
        case .networkDelay: "clock.arrow.2.circlepath"
        case .blockSites: "hand.raised"
        case .allowSites: "checklist"
        case .disconnect: "wifi.slash"
        case .blockApps: "nosign"
        case .launchDelay: "hourglass"
        case .sessionLimit: "timer"
        case .quitApps: "xmark.app"
        case .singleApp: "macwindow"
        case .volume: "speaker.wave.1"
        case .scrollSpeed: "computermouse"
        case .typedPrompt: "keyboard"
        case .pause: "pause.circle"
        case .saveWork: "square.and.arrow.down"
        }
    }

    func level(_ level: Int, of restriction: Restriction) -> String {
        switch restriction {
        case .grayscale, .saveWork, .blockSites, .allowSites, .disconnect, .blockApps, .quitApps, .singleApp: "On"
        case .networkSpeed: "\(level) Mbps"
        case .networkDelay: "+\(level) ms"
        case .launchDelay: "\(level) sec"
        case .sessionLimit: "\(level) min"
        case .scrollSpeed: "\(level)%"
        case .brightness: "At most \(level)%"
        case .volume: level == 0 ? "Mute" : "At most \(level)%"
        case .warmth, .vignette: "\(level)%"
        case .refreshRate: level == Restriction.lowestRate ? "Lowest rate" : "\(level) Hz"
        case .typedPrompt, .pause: "Every \(level) min"
        }
    }

    func name(_ category: Restriction.Category) -> String {
        switch category {
        case .display: "Display"
        case .network: "Network"
        case .apps: "Apps"
        case .soundAndInput: "Sound and input"
        case .interruptions: "Interruptions"
        }
    }

    func name(_ preset: WindDownPreset) -> String {
        switch preset {
        case .gentle: "Gentle"
        case .standard: "Standard"
        case .strict: "Strict"
        }
    }

    /// The preset in one or two sentences, for the setup guide.
    func summary(_ preset: WindDownPreset) -> String {
        let hour = "It starts \(minutes(preset.windDownMinutes)) before lock time. "
        return switch preset {
        case .gentle: hour + "The screen gets warmer and darker, and it loses its colors in the last 15 minutes."
        case .standard: hour + "The screen loses its colors, the internet gets slow, video sites do not open, and short pauses cover the screen."
        case .strict: hour + "The same steps as Standard, but earlier and stronger. It also blocks social media, news, and shopping."
        }
    }

    func name(_ group: SiteGroup) -> String {
        switch group {
        case .video: "Video"
        case .social: "Social"
        case .news: "News"
        case .shopping: "Shopping"
        }
    }

    /// What the restriction does, for the settings.
    func explanation(_ restriction: Restriction) -> String {
        switch restriction {
        case .grayscale: "The display shows no colors."
        case .brightness: "The display is darker."
        case .warmth: "The display shows less blue light."
        case .vignette: "The edges of the display are dark."
        case .refreshRate: "Movement on the display is less smooth."
        case .networkSpeed: "Downloads and uploads are slower."
        case .networkDelay: "Each web page needs more time before it starts to load."
        case .blockSites: "The sites in the list below do not open."
        case .allowSites: "Only the sites in the list below open. Mail, messages, and other network services also stop."
        case .disconnect: "The Mac has no network. This also stops calls, messages, and downloads."
        case .blockApps: "The selected apps do not open. An app that is already open stays open."
        case .launchDelay: "Each app opens after a wait. An app that is already open has no wait."
        case .sessionLimit: "Each selected app quits after you use it for this time. It does not open again until wake time."
        case .quitApps: "The selected apps quit 5 minutes after a warning. An app with unsaved work asks you first."
        case .singleApp: "When you select an app, all other apps hide."
        case .volume: "The sound is not louder than this limit."
        case .scrollSpeed: "Scrolling is slower in all apps."
        case .typedPrompt: "A question covers the screen. You type what you are doing before you continue."
        case .pause: "The screen is covered for 30 seconds."
        case .saveWork: "A message reminds you to save your work."
        }
    }

    // MARK: Other apps

    func title(_ notice: AppLimits.Notice) -> String {
        switch notice {
        case .blocked(let app): "\(app) is blocked"
        case .timeUsed(let app): "No more time for \(app)"
        case .closing(let apps, _): apps.count == 1 ? "\(apps[0]) quits soon" : "\(apps.count) apps quit soon"
        }
    }

    func symbol(_ notice: AppLimits.Notice) -> String {
        switch notice {
        case .blocked: symbol(.blockApps)
        case .timeUsed: symbol(.sessionLimit)
        case .closing: symbol(.saveWork)
        }
    }

    func detail(_ notice: AppLimits.Notice, now: Date, wakeTime: Date) -> String {
        switch notice {
        case .blocked, .timeUsed: "You can open it again at \(clock(wakeTime))."
        case .closing(let apps, let end): (apps.count == 1 ? "" : apps.joined(separator: ", ") + ". ") + "Save your work in the next \(timer(from: now, to: end))."
        }
    }

    // MARK: Times of the steps

    /// The time of day when a step starts on a night without debt. Example: "Starts at 20:30".
    func start(_ step: WindDownStep, lockTime: ClockTime) -> String { "Starts at \(time(minutesBefore: step.minutesBefore, lockTime: lockTime))" }

    func time(minutesBefore minutes: Int, lockTime: ClockTime) -> String {
        let day = SleepDay(year: 2026, month: 1, day: 1)
        return clock(day.date(at: lockTime, in: timeZone).addingTimeInterval(Double(-minutes * 60)))
    }

    /// The level in a bar of the timeline.
    func shortLevel(_ level: Int, of restriction: Restriction) -> String {
        switch restriction {
        case .brightness, .volume: level == 0 ? "Mute" : "\(level)%"
        case .refreshRate: level == Restriction.lowestRate ? "Lowest" : "\(level) Hz"
        case .typedPrompt, .pause: "\(level) min"
        default: self.level(level, of: restriction)
        }
    }

    /// Example: "The Mac locks in 15 minutes."
    func timeLeft(now: Date, lockTime: Date, session: AppModel.Session?) -> String {
        let end = session?.end ?? lockTime
        return "The Mac locks in \(minutes(max(1, Int((end.timeIntervalSince(now) / 60).rounded(.up)))))."
    }

    // MARK: Ledger

    /// Example: "You borrowed 30 minutes. You now owe 90 minutes. The Mac locks at 20:30 tonight."
    public func ledger(_ night: NightRecord, debt: Int, tonight: NightSchedule) -> String {
        let borrowed = night.borrowBlocks.reduce(0) { $0 + ($1.minutesCharged ?? 0) }
        var text = borrowed > 0 ? "You borrowed \(minutes(borrowed)). " : ""
        if debt > 0 { text += borrowed > 0 ? "You now owe \(minutes(debt)). " : "You owe \(minutes(debt)). " }
        return text + "The Mac locks at \(clock(tonight.lockTime)) tonight."
    }

    struct Line: Hashable {
        var symbol: String
        var text: String
        var detail: String?
    }

    /// All events of a night, for the morning panel and the day details.
    func events(_ night: NightRecord) -> [Line] {
        var lines = night.borrowBlocks.map { block in
            let used = block.minutesCharged.map { "Borrowed \(minutes($0))" } ?? "Borrowed time"
            let full = block.endType == .abnormal ? " (all of it counts, because the app was stopped)" : ""
            return Line(symbol: "desktopcomputer", text: "\(clock(block.start)) — \(used)\(full)", detail: block.reason)
        }
        if let unlock = night.emergency {
            lines.append(Line(symbol: "exclamationmark.circle", text: "\(clock(unlock.start)) — Emergency unlock", detail: unlock.reason))
        }
        if night.isSettled || night.checkIn != nil {
            let items = night.checkIn?.checkedItems ?? []
            lines.append(Line(symbol: "bed.double", text: checkInResult(night), detail: items.isEmpty ? nil : "Checked: " + items.joined(separator: ", ")))
        }
        if let wakes = wakes(night) { lines.append(Line(symbol: "sun.min", text: wakes)) }
        lines += night.tamperEvents.map { Line(symbol: "exclamationmark.triangle", text: "\(clock($0.time)) — \(tamper($0.kind))") }
        return lines
    }

    private func tamper(_ kind: TamperEvent.Kind) -> String {
        switch kind {
        case .daemonStopped, .appStopped: "Poor Richard was stopped"
        case .clockChanged: "The clock was changed"
        case .timeZoneChanged: "The time zone was changed"
        case .filesDeleted: "Files were deleted"
        }
    }

    /// The result in words, for VoiceOver and tooltips.
    public func result(_ status: NightStatus) -> String {
        if status.isAway { return "The Mac was off or asleep" }
        var parts = status.overall == .clean ? ["Successful night"] : []
        switch status.mac {
        case .onTime: break
        case .borrowed(let count): parts.append("Borrowed \(minutes(count))")
        case .emergency: parts.append("Emergency unlock")
        }
        switch status.bed {
        case .onTime: break
        case .late(let late): parts.append(late.map { "\(minutes($0)) late to bed" } ?? "Late to bed")
        case .none: parts.append("Bedtime not confirmed")
        }
        if status.hasTamper { parts.append("The app, its files, or the clock was changed") }
        if status.isPlanned { parts.append("Planned late night") }
        return parts.joined(separator: ". ")
    }

    /// Example: "November 3. Successful night. Locked at 21:30. In bed at 22:05."
    public func accessibilityLabel(_ day: SleepDay, night: NightRecord?, tonight: NightSchedule) -> String {
        if let night, night.isSettled {
            var text = "\(self.day(day)). \(result(night.status))."
            if !night.status.isAway { text += " Locked at \(clock(night.earlyLock ?? night.schedule.lockTime))." }
            if let checkIn = night.checkIn { text += " In bed at \(clock(checkIn.time))." }
            return text
        }
        if day == tonight.day { return "\(self.day(day)). Tonight. Lock time \(clock(tonight.lockTime)). Bedtime \(clock(tonight.bedtime))." }
        return self.day(day)
    }

    // MARK: Statistics

    func name(_ period: Statistics.Period) -> String {
        switch period {
        case .fourWeeks: "4 weeks"
        case .twelveWeeks: "12 weeks"
        case .year: "1 year"
        case .all: "All"
        }
    }

    func percent(_ share: Double) -> String { share.formatted(.percent.precision(.fractionLength(0)).locale(locale)) }

    /// A clock time from minutes after 12:00 noon.
    func clock(minutesAfterNoon: Double) -> String {
        let minutes = (Int(minutesAfterNoon.rounded()) + 720) % 1440
        return time(minutesBefore: 0, lockTime: ClockTime(minutes / 60, minutes % 60))
    }

    /// Example: "18 of 26 nights".
    func cleanNights(_ totals: Statistics.Totals) -> String { "\(totals.clean) of \(nights(totals.nights))" }

    func nights(_ count: Int) -> String { count == 1 ? "1 night" : "\(count) nights" }

    /// Example: "95 minutes" or "8 h 52 min".
    func duration(_ count: Int) -> String { count < 120 ? minutes(count) : count % 60 == 0 ? "\(count / 60) h" : "\(count / 60) h \(count % 60) min" }

    /// Example: "23 minutes before bedtime".
    func lateness(_ minutesAfterBedtime: Double) -> String {
        let count = Int(minutesAfterBedtime.rounded())
        return count == 0 ? "At bedtime" : "\(minutes(abs(count))) \(count < 0 ? "before" : "after") bedtime"
    }

    /// Example: "Nov 3 – Nov 9" or "Nov 2026".
    func range(_ step: Statistics.Step, isMonth: Bool) -> String {
        if isMonth { return shortMonth(step.first, withYear: true) }
        return step.first == step.last ? shortDay(step.first) : "\(shortDay(step.first)) – \(shortDay(step.last))"
    }

    func shortDay(_ day: SleepDay, withYear: Bool = false) -> String {
        var style = Date.FormatStyle(locale: locale).month(.abbreviated).day()
        if withYear { style = style.year() }
        style.timeZone = timeZone
        return day.date(at: ClockTime(12), in: timeZone).formatted(style)
    }

    /// Example: "Nov" or "Jan 2027".
    func shortMonth(_ day: SleepDay, withYear: Bool) -> String {
        var style = Date.FormatStyle(locale: locale).month(.abbreviated)
        if withYear { style = style.year() }
        style.timeZone = timeZone
        return day.date(at: ClockTime(12), in: timeZone).formatted(style)
    }

    // MARK: Cards

    func name(_ category: CardCategory) -> String {
        switch category {
        case .artworks: "Great artworks"
        case .history: "This day in history"
        case .chess: "Famous chess moments"
        case .wisdom: "Wisdom texts"
        case .space: "Space and astronomy"
        case .science: "Ideas in science"
        case .mathematics: "Ideas in mathematics"
        case .poems: "Short poems"
        case .places: "Great buildings and places"
        case .nature: "Living things"
        case .inventions: "Inventions and engineering"
        case .thoughtExperiments: "Thought experiments"
        }
    }

    func shortName(_ category: CardCategory) -> String {
        switch category {
        case .artworks: "Artworks"
        case .history: "History"
        case .chess: "Chess"
        case .wisdom: "Wisdom"
        case .space: "Space"
        case .science: "Science"
        case .mathematics: "Mathematics"
        case .poems: "Poems"
        case .places: "Places"
        case .nature: "Living things"
        case .inventions: "Inventions"
        case .thoughtExperiments: "Thought experiments"
        }
    }

    func symbol(_ category: CardCategory) -> String {
        switch category {
        case .artworks: "paintpalette"
        case .history: "clock.arrow.circlepath"
        case .chess: "checkerboard.rectangle"
        case .wisdom: "text.book.closed"
        case .space: "moon.stars"
        case .science: "atom"
        case .mathematics: "function"
        case .poems: "text.quote"
        case .places: "building.columns"
        case .nature: "leaf"
        case .inventions: "gearshape.2"
        case .thoughtExperiments: "brain.head.profile"
        }
    }

    /// The question for a night without a confirmation.
    public func morningQuestion(_ night: NightRecord) -> String { "Were you in bed by \(clock(night.schedule.bedtime))?" }

    /// The line about tomorrow's card on the lock screen. Example: "Go to bed by 22:30. Then you can choose a card tomorrow morning: Artworks · Chess".
    public func cardLine(_ night: NightRecord, categories: [CardCategory], now: Date) -> String {
        guard night.canEarnCard else { return "You get no card tomorrow morning." }
        let bedtime = clock(night.schedule.bedtime)
        if night.checkIn == nil, now > night.schedule.bedtime { return "If you were already in bed by \(bedtime), do not confirm now. The app asks you in the morning." }
        var seen = Set<CardCategory>()
        let names = categories.filter { seen.insert($0).inserted }.map(shortName).joined(separator: " · ")
        return (night.checkIn == nil ? "Go to bed by \(bedtime). Then you can" : "You can")
            + " choose a card tomorrow morning" + (names.isEmpty ? "." : ": \(names)")
    }

    // MARK: Errors

    /// One sentence for each reason that a rule refuses an action.
    public func problems(_ error: RuleError) -> [String] {
        switch error {
        case .invalidSettings(let list): list.map(problem)
        case .settingsClosed: ["You cannot change the settings now."]
        case .planNeedsZeroDebt: ["You can plan a late night only when you owe no minutes."]
        case .planNeedsMoreNotice: ["Plan a late night at least 24 hours before its lock time."]
        case .planLimitReached: ["You can plan 2 late nights in each month."]
        case .planExists: ["This night already has a plan."]
        case .planNotLater: ["The lock time and the bedtime must both be later than normal."]
        case .planInvalid: ["Bedtime must be 15 minutes to 3 hours after lock time, and before wake time."]
        default: ["This is not available now."]
        }
    }
}
