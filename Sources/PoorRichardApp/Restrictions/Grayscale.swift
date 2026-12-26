import Foundation
import PoorRichardCore

/// Uses the color filter of the Accessibility settings. The functions are private, so the restriction is not available if macOS removes them.
///
/// macOS keeps the filter after the end of the app. The backup has the filter of the user.
@MainActor final class Grayscale: RestrictionDriver {
    private struct Functions {
        let isGray: @convention(c) () -> Bool
        let setGray: @convention(c) (Bool) -> Void
        let isFilterOn: @convention(c) (Int) -> Bool
        let setFilterOn: @convention(c) (Int, Bool) -> Void
        let filterType: @convention(c) (Int) -> Int
        let setFilterType: @convention(c) (Int, Int) -> Void

        init?() {
            func find<T>(_ library: String, _ name: String, _: T.Type) -> T? {
                guard let library = dlopen(library, RTLD_NOW), let symbol = dlsym(library, name) else { return nil }
                return unsafeBitCast(symbol, to: T.self)
            }
            let access = "/System/Library/PrivateFrameworks/UniversalAccess.framework/UniversalAccess"
            let media = "/System/Library/Frameworks/MediaAccessibility.framework/MediaAccessibility"
            guard let isGray = find(access, "UAGrayscaleIsEnabled", (@convention(c) () -> Bool).self),
                  let setGray = find(access, "UAGrayscaleSetEnabled", (@convention(c) (Bool) -> Void).self),
                  let isFilterOn = find(media, "MADisplayFilterPrefGetCategoryEnabled", (@convention(c) (Int) -> Bool).self),
                  let setFilterOn = find(media, "MADisplayFilterPrefSetCategoryEnabled", (@convention(c) (Int, Bool) -> Void).self),
                  let filterType = find(media, "MADisplayFilterPrefGetType", (@convention(c) (Int) -> Int).self),
                  let setFilterType = find(media, "MADisplayFilterPrefSetType", (@convention(c) (Int, Int) -> Void).self) else { return nil }
            self.isGray = isGray
            self.setGray = setGray
            self.isFilterOn = isFilterOn
            self.setFilterOn = setFilterOn
            self.filterType = filterType
            self.setFilterType = setFilterType
        }
    }

    private static let functions = Functions()
    private static let colorCategory = 1
    private let backup: RestrictionBackup

    init(backup: RestrictionBackup) { self.backup = backup }

    var isAvailable: Bool { Self.functions != nil }

    func apply(level: Int) {
        guard let functions = Self.functions, !functions.isGray() else { return }
        if backup.values.colorFilter == nil {
            backup.values.colorFilter = .init(isOn: functions.isFilterOn(Self.colorCategory), type: functions.filterType(Self.colorCategory))
        }
        functions.setGray(true)
        appLog.info("grayscale on")
    }

    func revert() {
        guard let functions = Self.functions, let old = backup.values.colorFilter else { return }
        functions.setGray(false)
        if old.type != functions.filterType(Self.colorCategory) { functions.setFilterType(Self.colorCategory, old.type) }
        if old.isOn { functions.setFilterOn(Self.colorCategory, true) } // The user has a filter for color blindness.
        backup.values.colorFilter = nil
        appLog.info("grayscale off")
    }
}
