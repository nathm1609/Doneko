import XCTest
@testable import Doneko

final class RecurrenceTests: XCTestCase {
    private var clock: FakeClock!
    private var store: TodoStore!
    private var calendar = Calendar(identifier: .gregorian)

    override func setUp() {
        super.setUp()
        calendar.timeZone = TimeZone(identifier: "UTC")!
        clock = FakeClock() // vendredi 15 janvier 2027, 8 h UTC
        store = TodoStore(clock: clock, calendar: calendar)
    }

    private func day(_ month: Int, _ day: Int) -> Date? {
        calendar.date(from: DateComponents(year: 2027, month: month, day: day))
    }

    private func advance(days: Int) {
        clock.current += TimeInterval(days * 86_400)
        store.refreshDay()
    }

    func testTypedRecurrenceIsRemovedFromTitle() {
        let cases: [(String, Recurrence, Date?)] = [
            ("Créatine tous les jours", .daily, nil),
            ("Créatine chaque jour", .daily, nil),
            ("Créatine toutes les semaines", .weekly, nil),
            ("Créatine chaque semaine", .weekly, nil),
            ("Créatine tous les mois", .monthly, nil),
            ("Créatine tous les lundis", .weekly, day(1, 18)),
            ("Créatine chaque lundi", .weekly, day(1, 18)),
            ("Créatine tous les vendredis", .weekly, day(1, 15)),
            ("Créatine tous les mois le 20", .monthly, day(1, 20)),
            ("Créatine le 20 tous les mois", .monthly, day(1, 20)),
        ]
        for (input, rule, due) in cases {
            let store = TodoStore(clock: clock, calendar: calendar)
            store.add(input)
            XCTAssertEqual(store.todos.first?.title, "Créatine", input)
            XCTAssertEqual(store.todos.first?.recurrence, rule, input)
            XCTAssertEqual(store.todos.first?.dueDate, due, input)
        }
    }

    func testRecurrenceCombinesWithFolderAndPriority() {
        store.add("Créatine #santé tous les jours !")
        let item = store.todos[0]
        XCTAssertEqual(item.title, "Créatine")
        XCTAssertEqual(item.recurrence, .daily)
        XCTAssertTrue(item.isPriority)
        XCTAssertEqual(store.folder(of: item)?.name, "santé")
    }

    func testBareRecurrenceStaysATitle() {
        store.add("tous les jours")
        XCTAssertEqual(store.todos.first?.title, "tous les jours")
        XCTAssertNil(store.todos.first?.recurrence)
    }

    func testCompletingCreatesNextOccurrenceForTomorrow() {
        store.add("Créatine #santé tous les jours !")
        let first = store.todos[0]

        store.complete(first.id)

        XCTAssertEqual(store.done.map(\.id), [first.id])
        XCTAssertTrue(store.today.isEmpty)
        XCTAssertEqual(store.later.count, 1)
        let next = store.later[0]
        XCTAssertNotEqual(next.id, first.id)
        XCTAssertEqual(next.title, "Créatine")
        XCTAssertEqual(next.dueDate, day(1, 16))
        XCTAssertEqual(next.recurrence, .daily)
        XCTAssertEqual(next.folderID, first.folderID)
        XCTAssertTrue(next.isPriority)
        XCTAssertNil(next.completedAt)

        advance(days: 1)
        XCTAssertEqual(store.today.map(\.id), [next.id])
    }

    func testMissedDaysDoNotPileUp() {
        store.add("Créatine tous les jours")
        store.complete(store.todos[0].id)
        advance(days: 4) // due le 16, on est le 19

        XCTAssertEqual(store.today.count, 1)
        store.complete(store.today[0].id)

        XCTAssertEqual(store.todos.map(\.dueDate), [day(1, 20)])
    }

    func testWeeklyKeepsItsWeekdayAfterMissedWeeks() {
        store.add("Poubelles tous les lundis") // lundi 18
        advance(days: 13) // jeudi 28

        store.complete(store.todos[0].id)

        XCTAssertEqual(store.todos.map(\.dueDate), [day(2, 1)])
    }

    func testMonthlyOnThe31stComesBackToThe31stAfterAShortMonth() {
        store.add("Loyer tous les mois le 31")
        for (month, last) in [(2, 28), (3, 31), (4, 30), (5, 31)] {
            clock.current = store.todos[0].dueDate!
            store.complete(store.todos[0].id)
            XCTAssertEqual(store.todos[0].dueDate, day(month, last))
        }
        // Une date choisie à la main devient le nouveau jour du mois.
        store.setDueDate(store.todos[0].id, day(6, 28))
        clock.current = day(6, 28)!
        store.complete(store.todos[0].id)
        XCTAssertEqual(store.todos[0].dueDate, day(7, 28))
    }

    func testMonthlyWithoutDateStartsFromToday() {
        store.add("Loyer tous les mois")
        store.complete(store.todos[0].id)
        XCTAssertEqual(store.todos.map(\.dueDate), [day(2, 15)])
    }

    func testCompletingEarlyMovesPastItsOwnDate() {
        store.add("Créatine tous les jours")
        store.complete(store.todos[0].id)

        store.complete(store.later[0].id) // celle de demain, faite aujourd'hui

        XCTAssertEqual(store.todos.map(\.dueDate), [day(1, 17)])
    }

    func testUndoRemovesNextOccurrenceAndRedoRestoresIt() {
        store.add("Créatine tous les jours")
        let first = store.todos[0]

        store.complete(first.id)
        store.undo()
        XCTAssertEqual(store.todos.map(\.id), [first.id])
        XCTAssertTrue(store.done.isEmpty)

        store.complete(first.id)
        XCTAssertEqual(store.todos.count, 1)
        XCTAssertEqual(store.todos.map(\.dueDate), [day(1, 16)])
    }

    func testUncompleteRemovesNextOccurrenceUnlessAlreadyDone() {
        store.add("Créatine tous les jours")
        let first = store.todos[0]
        store.complete(first.id)

        store.uncomplete(first.id)
        XCTAssertEqual(store.todos.map(\.id), [first.id])

        store.complete(first.id)
        let next = store.later[0]
        store.complete(next.id)
        store.uncomplete(first.id)
        XCTAssertTrue(store.done.contains { $0.id == next.id })
    }

    func testStoppingRecurrenceCreatesNoNextOccurrence() {
        store.add("Créatine tous les jours")
        let id = store.todos[0].id

        store.setRecurrence(id, nil)
        store.complete(id)

        XCTAssertTrue(store.todos.isEmpty)
    }

    func testMenuRecurrenceCanBeUndone() {
        store.add("Créatine")
        let id = store.todos[0].id

        store.setRecurrence(id, .weekly)
        XCTAssertEqual(store.todos[0].recurrence, .weekly)

        store.undo()
        XCTAssertNil(store.todos[0].recurrence)
    }

    func testEditKeepsRecurrenceUnlessRetyped() {
        store.add("Créatine tous les jours")
        let id = store.todos[0].id

        store.edit(id, title: "Créatine 5 g")
        XCTAssertEqual(store.todos[0].recurrence, .daily)

        store.edit(id, title: "Créatine 5 g tous les mois")
        XCTAssertEqual(store.todos[0].title, "Créatine 5 g")
        XCTAssertEqual(store.todos[0].recurrence, .monthly)
    }

    func testPurgeRemovesDoneOccurrenceAndKeepsNext() {
        store.add("Créatine tous les jours")
        store.complete(store.todos[0].id)
        advance(days: 1)

        store.purgeDone()

        XCTAssertTrue(store.done.isEmpty)
        XCTAssertEqual(store.today.count, 1)
    }
}
