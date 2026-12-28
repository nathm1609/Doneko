import XCTest
@testable import Doneko

final class DailyBackupTests: XCTestCase {
    private var clock: FakeClock!
    private var store: TodoStore!
    private var folder: URL!
    private var backup: DailyBackup!

    override func setUp() {
        super.setUp()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        clock = FakeClock() // 15 janvier 2027, 8 h UTC
        store = TodoStore(clock: clock, calendar: calendar)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        backup = DailyBackup(store: store, folder: folder, clock: clock, calendar: calendar)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private var names: [String] { backup.backups.map(\.url.lastPathComponent) }

    func testOneCopyPerDayAndOnlySevenAreKept() throws {
        XCTAssertTrue(backup.run())
        XCTAssertEqual(names, []) // liste vide

        store.add("Lait")
        backup.run()
        try Data().write(to: folder.appendingPathComponent("notes.json")) // pas à nous : jamais effacé
        for _ in 1...8 {
            clock.current += 86_400
            backup.run()
            backup.run()
        }
        XCTAssertEqual(names.count, 7)
        XCTAssertEqual(names.first, "2027-01-23.json")
        XCTAssertEqual(names.last, "2027-01-17.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("notes.json").path))
    }

    func testRestoreBringsBackOnlyLostTasksWithTheirFolder() {
        ["Lait #courses", "Pain", "Banque", "Vélo"].forEach { store.add($0) }
        backup.run()
        let id = { (title: String) in self.store.todos.first { $0.title == title }!.id }
        store.delete(id("Lait"))
        store.deleteFolder(store.folders[0].id)
        store.complete(id("Pain")) // faite puis vidée : elle ne revient pas
        store.edit(id("Banque"), title: "Banque en ligne")
        clock.current += 86_400
        store.purgeDone()

        XCTAssertEqual(backup.restore(backup.backups[0]), 1)
        XCTAssertEqual(store.todos.map(\.title), ["Lait", "Banque en ligne", "Vélo"])
        XCTAssertEqual(store.folder(of: store.todos[0])?.name, "courses")
        XCTAssertEqual(backup.restore(backup.backups[0]), 0)

        store.undo()
        XCTAssertEqual(store.todos.map(\.title), ["Banque en ligne", "Vélo"])
    }

    func testAnUnreadableCopyOrFolderIsReported() throws {
        store.add("Lait")
        try Data().write(to: folder) // un fichier à la place du dossier
        XCTAssertFalse(backup.run())
        try FileManager.default.removeItem(at: folder)

        backup.run()
        try Data("abîmé".utf8).write(to: backup.backups[0].url)
        XCTAssertNil(backup.restore(backup.backups[0]))
        XCTAssertEqual(store.todos.map(\.title), ["Lait"])
    }
}
