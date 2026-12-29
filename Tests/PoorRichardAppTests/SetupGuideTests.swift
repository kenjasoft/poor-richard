import Foundation
import Testing
import PoorRichardSystem
@testable import PoorRichardCore
@testable import PoorRichardApp

@MainActor @Suite struct SetupGuideTests {
    @Test func theAppDoesNothingBeforeTheAgreement() throws {
        let bench = try Bench(needsSetup: true)
        bench.go(1, 21, 15)
        #expect(bench.model.needsSetup)
        #expect(bench.restrictions.levels.isEmpty && bench.model.interruption == nil && !bench.model.showsSaveNotice)
        bench.go(1, 23)
        #expect(!bench.lock.isShowing)
        bench.go(2, 8)
        #expect(bench.model.morningPanel == nil)
        #expect(bench.model.canEditSettings)
        try bench.restart() // The guide comes again after a restart.
        #expect(bench.model.needsSetup)
    }

    @Test func theGuideStartsTheRules() throws {
        let bench = try Bench(needsSetup: true)
        var settings = RuleSettings()
        settings.checklist = ["Teeth"]
        settings.lockTime = ClockTime(22, 0)
        settings.bedtime = ClockTime(23, 0)
        WindDownPreset.gentle.apply(to: &settings)
        var wrong = settings
        wrong.enabledCategories = [.chess]
        #expect(bench.model.finishSetup(with: wrong) == .invalidSettings([.tooFewCategories]))
        #expect(bench.model.needsSetup)
        #expect(bench.model.finishSetup(with: settings) == nil)
        #expect(!bench.model.needsSetup)
        bench.go(1, 21, 50)
        #expect(bench.model.phase == .windDown)
        #expect(bench.restrictions.levels[.grayscale] != nil && bench.restrictions.levels[.networkSpeed] == nil)
        bench.go(1, 22, 0)
        #expect(bench.lock.isShowing)
        #expect(bench.model.engine.state.settings.checklist == ["Teeth"])
    }

    /// There is no time to prepare cards, so the bundled ones replace them. The selection is random, so this tries it some times.
    @Test func theFirstEveningHasCardsOfAllBundledCategories() throws {
        for _ in 0..<12 {
            let bench = try Bench(needsSetup: true)
            bench.go(1, 21, 17)
            #expect(bench.model.finishSetup(with: RuleSettings()) == nil)
            bench.model.update()
            let plan = try #require(bench.model.engine.state.cards), cards = try #require(plan.prepared)
            #expect(Set(cards.offered.compactMap(CardCategory.init(cardID:))) == Set(CardCategory.bundled))
            for (id, wanted) in zip(cards.offered, plan.selection.offered) where CardCategory.bundled.contains(wanted) { #expect(CardCategory(cardID: id) == wanted) }
        }
    }

    @Test func noPauseInterruptsTheEndOfTheGuide() throws {
        let bench = try Bench(needsSetup: true)
        bench.go(1, 21, 17)
        #expect(bench.model.finishSetup(with: RuleSettings()) == nil)
        #expect(bench.model.phase == .windDown && bench.model.interruption == nil)
        bench.go(1, 21, 19)
        #expect(bench.model.interruption == nil)
        bench.go(1, 21, 20)
        #expect(bench.model.interruption == .pause(until: nov(1, 21, 20) + 30))
    }
}

@Suite struct InstallerTests {
    /// Runs the text in a shell, but only prints the words of the last command.
    @Test func theCommandKeepsDifficultPathsTogether() throws {
        let path = "/tmp/It's \"new\" $(touch x) `y` \\ app/Poor Richard.app"
        let command = Installer.command(app: path, requirement: "cdhash H\"ab12\"", user: 501, arguments: ["--test", "a b"])
        let copy = try #require(command.firstRange(of: "/usr/bin/ditto "))
        let end = try #require(command[copy.upperBound...].firstRange(of: " \"$A\";"))
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", "printf %s " + command[copy.upperBound..<end.lowerBound]]
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        #expect(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == path)
        #expect(command.contains("-R='cdhash H\"ab12\"'"))
        #expect(command.contains("install.sh\" 501 '--test' 'a b' 2>&1"))
    }

    /// A download has a part for Apple silicon and a part for Intel. `codesign` checks each part.
    @Test func theCheckAcceptsAllPartsOfTheSameAppOnly() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "InstallerTests-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        func app(_ name: String, program: String) throws -> URL {
            let app = folder.appending(path: name), programs = app.appending(path: "Contents/MacOS")
            try FileManager.default.createDirectory(at: programs, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: URL(filePath: program), to: programs.appending(path: "Program"))
            let info = ["CFBundleExecutable": "Program", "CFBundleIdentifier": "test.program", "CFBundlePackageType": "APPL"]
            try PropertyListEncoder().encode(info).write(to: app.appending(path: "Contents/Info.plist"))
            try #require(run("/usr/bin/codesign --force --sign - '\(app.path)' 2>/dev/null") == 0)
            return app
        }
        func run(_ command: String) throws -> Int32 {
            let process = Process()
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = ["-c", command]
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }
        let original = try app("Original.app", program: "/usr/bin/true"), other = try app("Other.app", program: "/usr/bin/false")
        let requirement = try CodeHash.requirement(for: original)
        #expect(requirement.components(separatedBy: " or ").count == 2)
        let command = Installer.command(app: "", requirement: requirement, user: 501, arguments: [])
        let start = try #require(command.firstRange(of: "/usr/bin/codesign")), end = try #require(command.firstRange(of: "/bin/bash"))
        let check = String(command[start.lowerBound..<end.lowerBound])
        #expect(try run("A='\(original.path)'; " + check) == 0)
        #expect(try run("A='\(other.path)'; " + check) != 0)
    }
}
