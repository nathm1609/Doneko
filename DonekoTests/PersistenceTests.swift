import XCTest
@testable import Doneko

final class PersistenceTests: XCTestCase {
    private var directory: URL!
    private var persistence: Persistence!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Sous-dossier inexistant : save doit le créer.
        persistence = Persistence(url: directory.appendingPathComponent("Doneko/todos.json"))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    func testRedownloadLeavesFileOutsideICloudUntouched() throws {
        try persistence.save(SavedList(items: [TodoItem(title: "Créatine", createdAt: Date(timeIntervalSince1970: 0), order: 0)]))
        persistence.redownload()
        XCTAssertEqual(persistence.load().items.map(\.title), ["Créatine"])
    }

    func testLoadWithoutFileReturnsEmptyList() {
        XCTAssertEqual(persistence.load().items, [])
    }

    func testSaveThenLoadRoundTripsEveryField() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let items = [
            TodoItem(title: "Faite", createdAt: date, completedAt: date + 60, isPriority: true, dueDate: date + 3600, order: 0),
            TodoItem(title: "À faire", createdAt: date, order: 1),
        ]

        try persistence.save(SavedList(items: items))

        XCTAssertEqual(persistence.load().items, items)
    }

    func testCorruptedFileIsMovedToBakAndLoadsEmpty() throws {
        try persistence.save(SavedList())
        try Data("pas du json".utf8).write(to: persistence.url)

        XCTAssertEqual(persistence.load().items, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: persistence.url.path))
        XCTAssertEqual(try String(contentsOf: persistence.backupURL, encoding: .utf8), "pas du json")
    }

    func testStoreSavesEveryChangeAndReloadsIt() {
        let store = TodoStore(persistence: persistence, clock: FakeClock())
        store.add("A")
        store.add("B")
        store.complete(store.todos[0].id)
        store.delete(store.todos[0].id)
        store.undo()

        let reloaded = TodoStore(persistence: persistence, clock: FakeClock())

        XCTAssertEqual(reloaded.todos, store.todos)
        XCTAssertEqual(reloaded.done, store.done)
        XCTAssertEqual(reloaded.todos.map(\.title), ["B"])
        XCTAssertEqual(reloaded.done.map(\.title), ["A"])
    }

    /// Doneko 1.1 n'écrivait ni `updatedAt` ni `deletedAt`.
    func testFileFromVersion1StillLoads() throws {
        try persistence.save(SavedList())
        let json = #"[{"createdAt":"2027-01-15T08:00:00Z","id":"6F1C1E52-8B0A-4F7C-9A11-2D8E5B7C4A10","isPriority":false,"order":0,"title":"Lait"}]"#
        try Data(json.utf8).write(to: persistence.url)

        XCTAssertEqual(persistence.load().items.map(\.title), ["Lait"])
    }

    /// Une version plus récente peut écrire une règle de répétition inconnue ici : la tâche reste, sans répétition,
    /// et le fichier n'est pas mis de côté.
    func testUnknownRecurrenceLoadsAsNoRecurrence() throws {
        try persistence.save(SavedList())
        let json = #"{"folders":[],"items":[{"createdAt":"2027-01-15T08:00:00Z","id":"6F1C1E52-8B0A-4F7C-9A11-2D8E5B7C4A10","isPriority":false,"order":0,"recurrence":"yearly","title":"Anniversaire"},{"createdAt":"2027-01-15T08:00:00Z","id":"7A2D2F63-9C1B-4E8D-8B22-3E9F6C8D5B21","isPriority":false,"order":1,"recurrence":"weekly","title":"Poubelles"}]}"#
        try Data(json.utf8).write(to: persistence.url)

        let items = persistence.load().items

        XCTAssertEqual(items.map(\.title), ["Anniversaire", "Poubelles"])
        XCTAssertEqual(items.map(\.recurrence), [nil, .weekly])
        XCTAssertFalse(FileManager.default.fileExists(atPath: persistence.backupURL.path))
    }
}
