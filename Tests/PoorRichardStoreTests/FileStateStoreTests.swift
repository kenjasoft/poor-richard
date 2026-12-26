import Foundation
import Testing
import PoorRichardCore
import PoorRichardTestSupport
@testable import PoorRichardStore

@Suite struct FileStateStoreTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "PoorRichardTests-\(UUID().uuidString)")
    var store: FileStateStore { FileStateStore(file: folder.appending(path: "sub/state.json")) }

    /// A state with a borrow block, a check-in, power events, and debt.
    func sampleState() throws -> AppState {
        let zone = TimeZone(identifier: "Asia/Tokyo")!
        let time = FakeTime(now: Date(timeIntervalSince1970: 1_793_502_000.123), timeZone: zone)
        var engine = RulesEngine(state: AppState(installedAt: time.now, timeZone: zone), time: time)
        time.now = engine.tonight.lockTime
        time.now = try engine.requestBorrow()
        _ = try engine.startBorrow(reason: "I must finish the tax form")
        time.advance(minutes: 7.31)
        try engine.checkIn(checkedItems: ["Teeth"])
        engine.record(PowerEvent(time: time.now, kind: .sleep))
        engine.record(TamperEvent(time: time.now, kind: .clockChanged))
        engine.advance()
        return engine.state
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    @Test func aNewInstallationHasNoState() throws { #expect(try store.load() == nil) }

    @Test func saveAndLoad() throws {
        defer { cleanUp() }
        let state = try sampleState()
        try store.save(state)
        let loaded = try #require(try store.load())
        #expect(loaded.debt == state.debt)
        #expect(loaded.nights.count == 1)
        #expect(loaded.settings == state.settings)
        #expect(loaded.nights[0].status == state.nights[0].status)
        #expect(loaded.nights[0].schedule == state.nights[0].schedule)
        // A second save and load must not change anything.
        try store.save(loaded)
        #expect(try store.load() == loaded)
    }

    @Test func aDamagedFileUsesTheBackup() throws {
        defer { cleanUp() }
        let state = try sampleState()
        try store.save(state)
        try store.save(state)
        try Data("{ damaged".utf8).write(to: store.file)
        #expect(try store.load()?.debt == state.debt)
        // The next save must not copy the damaged file over the backup.
        try store.save(state)
        #expect(try FileStateStore(file: store.backup).load()?.debt == state.debt)
    }

    @Test func twoDamagedFilesAreAnErrorAndNotANewState() throws {
        defer { cleanUp() }
        try store.save(try sampleState())
        try Data().write(to: store.file)
        #expect(throws: StateStoreError.damaged) { try store.load() }
    }

    @Test func aFileFromANewerVersionIsRefused() throws {
        defer { cleanUp() }
        try FileManager.default.createDirectory(at: store.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"version": 99}"#.utf8).write(to: store.file)
        #expect(throws: StateStoreError.newerVersion(99)) { try store.load() }
    }
}

@Suite struct FileUserDataStoreTests {
    @Test func saveLoadAndDamage() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "PoorRichardTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = FileUserDataStore(file: folder.appending(path: "user.json"))
        #expect(store.load() == UserData())
        var data = UserData()
        data.noteBook.setText("Call the dentist", for: SleepDay(year: 2026, month: 11, day: 1))
        data.lastMorningPanel = SleepDay(year: 2026, month: 11, day: 1)
        try store.save(data)
        #expect(store.load() == data)
        try Data("{".utf8).write(to: store.file)
        #expect(store.load() == UserData())
        #expect(FileManager.default.fileExists(atPath: store.file.path + ".damaged"))
    }
}
