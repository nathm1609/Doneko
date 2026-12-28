import XCTest
@testable import Doneko

final class MonthGridTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        calendar.firstWeekday = 2
        return calendar
    }()

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testSixWeeksStartingOnMonday() {
        // Février 2027 commence un lundi ; mars contient le passage à l'heure d'été.
        for (month, first) in [(day(2027, 1, 15), day(2026, 12, 28)), (day(2027, 2, 1), day(2027, 2, 1)), (day(2027, 3, 31), day(2027, 3, 1)), (day(2027, 8, 1), day(2027, 7, 26))] {
            let days = MonthGrid.days(of: month, calendar: calendar)
            XCTAssertEqual(days.count, 42)
            XCTAssertEqual(days.first, first)
            XCTAssertEqual(days, days.map(calendar.startOfDay))
            XCTAssertEqual(Set(days).count, 42)
        }
    }

    func testPresetsHaveNoDuplicates() {
        let titles = { (date: Date) in MonthGrid.presets(today: date, calendar: self.calendar).map(\.title) }
        XCTAssertEqual(titles(day(2026, 12, 29)), ["Aujourd'hui", "Demain", "Lundi", "Dans 7 j"]) // mardi
        XCTAssertEqual(titles(day(2027, 1, 3)), ["Aujourd'hui", "Demain", "Dans 7 j"]) // dimanche
        XCTAssertEqual(titles(day(2027, 1, 4)), ["Aujourd'hui", "Demain", "Dans 7 j"]) // lundi
    }

    func testMonthTitle() {
        XCTAssertEqual(MonthGrid.title(of: day(2027, 8, 1)), "Août 2027")
    }
}
