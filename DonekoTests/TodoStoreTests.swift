import XCTest
@testable import Doneko

final class FakeClock: Clock {
    var current = Date(timeIntervalSince1970: 1_800_000_000)
    func now() -> Date { current }
}

final class TodoStoreTests: XCTestCase {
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

    private func due(_ title: String) -> Date? {
        store.todos.first { $0.title == title }?.dueDate
    }

    func testAddTrimsTitleAndAppendsInOrder() {
        store.add("  Acheter des croquettes \n")
        store.add("Vider la litière")

        XCTAssertEqual(store.todos.map(\.title), ["Acheter des croquettes", "Vider la litière"])
        XCTAssertEqual(store.todos.first?.createdAt, clock.current)
    }

    func testUndoRemovesTheAddedTaskBeforeOlderActions() {
        store.add("Croquettes")
        store.complete(store.todos[0].id)
        XCTAssertTrue(store.add("Litière"))

        store.undo()
        XCTAssertTrue(store.todos.isEmpty)
        XCTAssertEqual(store.done.map(\.title), ["Croquettes"])

        store.undo()
        XCTAssertEqual(store.todos.map(\.title), ["Croquettes"])
        store.undo()
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertFalse(store.canUndo)
    }

    func testRelativeAndShortDatesAreUnderstood() {
        // Vendredi 15 janvier 2027.
        let cases: [(String, Date?)] = [
            ("lundi prochain", day(1, 18)), ("pour vendredi prochain", day(1, 22)),
            ("semaine prochaine", day(1, 18)), ("la semaine prochaine", day(1, 18)),
            ("dans 3 jours", day(1, 18)), ("dans un jour", day(1, 16)), ("dans une semaine", day(1, 22)),
            ("dans 2 semaines", day(1, 29)), ("dans 2 mois", day(3, 15)),
            ("20/01", day(1, 20)), ("le 20/01", day(1, 20)), ("pour le 5/02", day(2, 5)), ("20/01/2027", day(1, 20)),
            ("20/02/27", day(2, 20)), ("aujourd'hui", day(1, 15)), ("Après-demain", day(1, 17)),
        ]
        for (i, (text, date)) in cases.enumerated() {
            store.add("Tâche \(i) \(text)")
            XCTAssertEqual(due("Tâche \(i)"), date, text)
        }
        // La même date l'an prochain, si elle est passée.
        store.add("Vœux 10/01")
        XCTAssertEqual(due("Vœux"), calendar.date(from: DateComponents(year: 2028, month: 1, day: 10)))
        for title in ["Boire 3/4", "Ouvert 24/24", "Réunion la semaine dernière", "Partir dans 3 heures"] {
            store.add(title)
            XCTAssertTrue(store.todos.contains { $0.title == title && $0.dueDate == nil }, title)
        }
    }

    func testDaysLateCountsFromTheDueDate() {
        store.add("Hier le 14 janvier 2027")
        store.add("Vieux le 1 janvier 2026")
        store.add("Aujourd'hui même aujourd'hui")
        store.add("Sans date")
        XCTAssertEqual(store.todos.map(store.daysLate), [1, 379, 0, 0])

        store.complete(store.todos[0].id)
        XCTAssertEqual(store.daysLate(store.done[0]), 0)
    }

    func testEditKeepsADateThatIsPartOfTheTitle() {
        store.add("Préparer la réunion de lundi demain")
        let id = store.todos[0].id

        store.edit(id, title: "Préparer la réunion de lundi")
        XCTAssertEqual(due("Préparer la réunion de lundi"), day(1, 16))
        store.edit(id, title: "Annuler la réunion de lundi !")
        XCTAssertEqual(due("Annuler la réunion de lundi"), day(1, 16))
        XCTAssertTrue(store.todos[0].isPriority)
        store.edit(id, title: "Annuler la réunion de lundi le 20")
        XCTAssertEqual(due("Annuler la réunion de lundi"), day(1, 20))
        store.edit(id, title: "Annuler la réunion mardi")
        XCTAssertEqual(due("Annuler la réunion"), day(1, 19))
    }

    func testAddIgnoresBlankTitle() {
        XCTAssertFalse(store.add("   "))
        XCTAssertTrue(store.items.isEmpty)
    }

    func testCompleteMovesItemToDoneWithClockDate() {
        store.add("A")
        store.add("B")
        let a = store.todos[0]
        clock.current += 60

        store.complete(a.id)

        XCTAssertEqual(store.todos.map(\.title), ["B"])
        XCTAssertEqual(store.done.map(\.title), ["A"])
        XCTAssertEqual(store.done.first?.completedAt, clock.current)
    }

    func testCompleteTwiceIsIgnored() {
        store.add("A")
        let id = store.todos[0].id
        store.complete(id)
        store.complete(id)

        store.undo()

        XCTAssertEqual(store.todos.map(\.title), ["A"])
        store.undo() // une seule complétion à annuler : il ne reste que l'ajout
        XCTAssertTrue(store.items.isEmpty)
    }

    func testUndoCompleteRestoresTodoAtSamePlace() {
        store.add("A")
        store.add("B")
        store.complete(store.todos[0].id)

        store.undo()

        XCTAssertEqual(store.todos.map(\.title), ["A", "B"])
        XCTAssertTrue(store.done.isEmpty)
    }

    func testDeleteAndUndoReinsertsItem() {
        store.add("A")
        store.add("B")
        store.delete(store.todos[0].id)
        XCTAssertEqual(store.todos.map(\.title), ["B"])

        store.undo()

        XCTAssertEqual(store.todos.map(\.title), ["A", "B"])
    }

    func testEditChangesTitleAndUndoRestoresIt() {
        store.add("A")
        let id = store.todos[0].id

        store.edit(id, title: " Nouveau titre ")
        XCTAssertEqual(store.todos[0].title, "Nouveau titre")

        store.undo()
        XCTAssertEqual(store.todos[0].title, "A")
    }

    func testEditIgnoresBlankOrUnchangedTitle() {
        store.add("A")
        let id = store.todos[0].id

        store.edit(id, title: "  ")
        store.edit(id, title: "A")

        XCTAssertEqual(store.todos[0].title, "A")
        store.undo() // rien à annuler que l'ajout
        XCTAssertTrue(store.items.isEmpty)
    }

    func testExclamationMarkAtEndMakesPriorityTaskOnTop() {
        store.add("Arroser le basilic")
        store.add("Payer le loyer !")
        store.add("Appeler le véto!!")

        XCTAssertEqual(store.todos.map(\.title), ["Payer le loyer", "Appeler le véto", "Arroser le basilic"])
        XCTAssertEqual(store.todos.map(\.isPriority), [true, true, false])
    }

    func testExclamationMarkElsewhereOrAloneIsNotPriority() {
        store.add("!important : relire")
        store.add(" ! ")

        XCTAssertEqual(store.todos.map(\.title), ["!important : relire"])
        XCTAssertFalse(store.todos[0].isPriority)
    }

    func testEditAddsOrRemovesPriorityAndUndoRestoresIt() {
        store.add("A")
        store.add("B")
        let b = store.todos[1].id

        store.edit(b, title: "B !")
        XCTAssertEqual(store.todos.map(\.title), ["B", "A"])

        store.edit(b, title: "B")
        XCTAssertEqual(store.todos.map(\.title), ["A", "B"])

        store.undo()
        XCTAssertEqual(store.todos.first?.isPriority, true)
    }

    func testSetPriorityMovesTaskOnTopAndUndoRestoresIt() {
        store.add("A le 20")
        store.add("B le 20")
        let b = store.todos[1].id

        store.setPriority(b, true)
        XCTAssertEqual(store.todos.map(\.title), ["B", "A"])
        XCTAssertEqual(due("B"), day(1, 20))

        store.setPriority(b, true)
        store.undo()
        XCTAssertEqual(store.todos.map(\.title), ["A", "B"])
        store.undo() // le deuxième appel n'a rien changé : c'est l'ajout de B qui s'annule
        XCTAssertEqual(store.todos.map(\.title), ["A"])
    }

    func testMoveDownAndUp() {
        ["A", "B", "C"].forEach { store.add($0) }
        let ids = store.todos.map(\.id)

        store.move(ids[0], to: ids[2])
        XCTAssertEqual(store.todos.map(\.title), ["B", "C", "A"])

        store.move(ids[0], to: ids[1])
        XCTAssertEqual(store.todos.map(\.title), ["A", "B", "C"])
    }

    func testMoveKeepsPriorityTasksOnTop() {
        ["Urgent !", "A", "B"].forEach { store.add($0) }
        let urgent = store.todos[0].id
        let b = store.todos[2].id

        store.move(b, to: urgent) // une tâche normale ne passe pas devant une prioritaire
        XCTAssertEqual(store.todos.map(\.title), ["Urgent", "B", "A"])
    }

    func testMovedOrderIsSavedAndSurvivesUndoOfEarlierEdit() {
        ["A", "B"].forEach { store.add($0) }
        let a = store.todos[0].id
        store.edit(a, title: "A2")
        store.move(a, to: store.todos[1].id)

        store.undo() // annule la modification, pas le déplacement

        XCTAssertEqual(store.todos.map(\.title), ["B", "A"])
    }

    func testFrenchDateAtEndSetsDueDateAndLeavesTitle() {
        [
            "Appeler le véto demain", "Sport Après-demain", "Courses lundi", "Ménage vendredi",
            "Payer le loyer le 20 !", "Rendre le livre le 3", "Banque le 14", "Gâteau pour le 1er", "Arroser aujourd’hui",
        ].forEach { store.add($0) }

        XCTAssertEqual(due("Appeler le véto"), day(1, 16))
        XCTAssertEqual(due("Sport"), day(1, 17))
        XCTAssertEqual(due("Courses"), day(1, 18))
        XCTAssertEqual(due("Ménage"), day(1, 22)) // vendredi un vendredi : la semaine prochaine
        XCTAssertEqual(due("Payer le loyer"), day(1, 20))
        XCTAssertEqual(store.todos.first { $0.title == "Payer le loyer" }?.isPriority, true)
        XCTAssertEqual(due("Rendre le livre"), day(2, 3)) // jour passé : le mois suivant
        XCTAssertEqual(due("Banque"), day(2, 14))
        XCTAssertEqual(due("Gâteau"), day(2, 1))
        XCTAssertEqual(due("Arroser"), day(1, 15))
    }

    func testDayAndMonthSetTheNextSuchDate() {
        [
            "Examen pour le 25 décembre", "Vacances le 1er août !", "Galette 14 janvier", "Impôts le 15 mai 2028",
            "Rendez-vous le 15 janvier", "Rien le 31 février", "Soldes le 10 DECEMBRE",
        ].forEach { store.add($0) }

        XCTAssertEqual(due("Examen"), day(12, 25))
        XCTAssertEqual(due("Vacances"), day(8, 1))
        XCTAssertEqual(store.todos.first { $0.title == "Vacances" }?.isPriority, true)
        // Jour déjà passé cette année : l'an prochain.
        XCTAssertEqual(due("Galette"), calendar.date(from: DateComponents(year: 2028, month: 1, day: 14)))
        XCTAssertEqual(due("Impôts"), calendar.date(from: DateComponents(year: 2028, month: 5, day: 15)))
        XCTAssertEqual(due("Rendez-vous"), day(1, 15))
        XCTAssertNil(due("Rien le 31 février"))
        XCTAssertEqual(due("Soldes"), day(12, 10))
    }

    func testPickedDateIsUsedUnlessOneIsTyped() {
        store.add("Examen", due: clock.current.addingTimeInterval(3 * 24 * 3600))
        store.add("Sport demain", due: day(3, 1))

        XCTAssertEqual(due("Examen"), day(1, 18)) // ramenée au début du jour
        XCTAssertEqual(due("Sport"), day(1, 16))
    }

    func testSetDueDateChangesOrRemovesItAndUndoRestoresIt() {
        store.add("Examen le 20")
        let id = store.todos[0].id

        store.setDueDate(id, day(12, 25)?.addingTimeInterval(3600))
        XCTAssertEqual(due("Examen"), day(12, 25))
        store.setDueDate(id, nil)
        XCTAssertNil(due("Examen"))
        XCTAssertEqual(store.today.map(\.title), ["Examen"])

        store.undo()
        XCTAssertEqual(due("Examen"), day(12, 25))
        store.undo()
        XCTAssertEqual(due("Examen"), day(1, 20))
    }

    func testDateWordsElsewhereOrAloneAreKeptInTitle() {
        ["demain", "Demain matin réunion", "Revoir le 40", "Payer ! demain"].forEach { store.add($0) }

        XCTAssertEqual(store.todos.compactMap(\.dueDate), [day(1, 16)])
        XCTAssertEqual(Set(store.todos.map(\.title)), ["demain", "Demain matin réunion", "Revoir le 40", "Payer"])
    }

    func testLaterTasksComeAfterTodayAndJoinItOnTheirDay() {
        ["B lundi", "C demain", "A"].forEach { store.add($0) }
        XCTAssertEqual(store.today.map(\.title), ["A"])
        XCTAssertEqual(store.later.map(\.title), ["C", "B"])
        XCTAssertEqual(store.summary, "Doneko — 1 tâche sur la table")

        clock.current += 86_400
        store.refreshDay()
        XCTAssertEqual(store.today.map(\.title), ["C", "A"])
        XCTAssertEqual(store.later.map(\.title), ["B"])

        store.move(store.later[0].id, to: store.today[0].id) // pas de passage d'une section à l'autre
        XCTAssertEqual(store.todos.map(\.title), ["C", "A", "B"])
    }

    func testEditKeepsDueDateUnlessANewOneIsTyped() {
        store.add("A demain")
        let id = store.todos[0].id

        store.edit(id, title: "A2")
        XCTAssertEqual(store.later.map(\.title), ["A2"])

        store.edit(id, title: "A2 aujourd'hui")
        XCTAssertEqual(store.today.map(\.title), ["A2"])

        store.undo()
        XCTAssertEqual(store.later.map(\.title), ["A2"])
    }

    func testUncompleteBringsTaskBackAtItsPlaceAndUndoRedoesIt() {
        ["A", "B"].forEach { store.add($0) }
        let a = store.todos[0].id
        store.complete(a)
        store.uncomplete(store.todos[0].id) // tâche pas faite : rien ne change

        store.uncomplete(a)
        XCTAssertEqual(store.todos.map(\.title), ["A", "B"])
        XCTAssertTrue(store.done.isEmpty)

        store.undo()
        XCTAssertEqual(store.done.map(\.title), ["A"])
    }

    func testMovingDoneTaskIntoListUncompletesIt() {
        ["A", "B", "C"].forEach { store.add($0) }
        let c = store.todos[2].id
        store.complete(c)

        store.move(c, to: store.todos[0].id)

        XCTAssertEqual(store.todos.map(\.title), ["C", "A", "B"])
        XCTAssertTrue(store.done.isEmpty)
    }

    func testSummaryCountsRemainingTasksWithPlural() {
        XCTAssertEqual(store.summary, "Doneko — plus rien sur la table")
        store.add("A")
        XCTAssertEqual(store.summary, "Doneko — 1 tâche sur la table")
        store.add("B")
        store.add("C")
        store.complete(store.todos[0].id)
        XCTAssertEqual(store.summary, "Doneko — 2 tâches sur la table")
    }

    func testUndoIsLastInFirstOut() {
        store.add("A")
        let id = store.todos[0].id
        store.complete(id)
        store.add("B")
        store.delete(id)

        store.undo() // annule la suppression : A revient, toujours faite
        XCTAssertEqual(store.done.map(\.title), ["A"])
        store.undo() // annule l'ajout de B
        XCTAssertTrue(store.todos.isEmpty)
        store.undo() // annule la complétion
        XCTAssertEqual(store.todos.map(\.title), ["A"])
        store.undo() // annule l'ajout de A
        XCTAssertFalse(store.canUndo)

        store.undo() // pile vide : rien ne se passe
        XCTAssertTrue(store.items.isEmpty)
    }
}
