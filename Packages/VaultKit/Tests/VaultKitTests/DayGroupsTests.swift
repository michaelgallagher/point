import Foundation
import Testing
@testable import VaultKit

struct DayGroupsTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        calendar.locale = Locale(identifier: "en_GB")
        return calendar
    }()

    private func at(_ day: String, _ hour: Int = 12) -> Date {
        calendar.date(byAdding: .hour, value: hour, to: DayGroups.day(ofTitle: day, calendar: calendar)!)!
    }

    private func note(_ title: String, _ date: Date) -> Note {
        Note(id: title + ".md", url: URL(filePath: "/v/\(title).md"), title: title, modified: date, created: date, isDownloaded: true)
    }

    @Test func daysGoUnderTodayYesterdayAndMonths() {
        let now = at("2026-12-25", 15)
        let notes = [("a", at("2026-12-25", 14)), ("b", at("2026-12-25", 0)), ("c", at("2026-12-24", 23)), ("d", at("2026-12-22")),
                     ("e", at("2026-12-22", 1)), ("f", at("2026-12-02")), ("g", at("2026-11-30")), ("h", at("2025-12-22"))].map { note($0.0, $0.1) }
        let sections = DayGroups.grouped(notes, now: now, calendar: calendar) { $0.modified }
        #expect(sections.map(\.label) == ["Today", "Yesterday", "December", "November", "December 2025"])
        #expect(sections.map { $0.days.map { $0.notes.map(\.title).joined() } } == [["ab"], ["c"], ["de", "f"], ["g"], ["h"]])
    }

    @Test func aFilesDateAheadOfTheClockIsToday() {
        let ahead = [note("a", at("2026-12-28")), note("b", at("2026-12-25", 9))]
        let byEdited = DayGroups.grouped(ahead, now: at("2026-12-25"), calendar: calendar) { $0.modified }
        #expect(byEdited.map(\.label) == ["Today"])
        #expect(byEdited[0].days.count == 1)
        let byDay = DayGroups.grouped(ahead, showsUpcoming: true, now: at("2026-12-25"), calendar: calendar) { $0.modified }
        #expect(byDay.map(\.label) == ["Upcoming, December", "Today"])
    }

    @Test func notesAboutNoDayComeLast() {
        let notes = [note("Plain", at("2026-12-25")), note("2026-12-01 - Old", at("2026-12-25")), note("2026-12-22 - New", at("2026-12-01"))]
        let day = { (note: Note) in DayGroups.day(ofTitle: note.title, calendar: self.calendar) }
        let sorted = DayGroups.sorted(notes, calendar: calendar, day: day)
        #expect(sorted.map(\.title) == ["2026-12-22 - New", "2026-12-01 - Old", "Plain"])
        let sections = DayGroups.grouped(sorted, showsUpcoming: true, now: at("2026-12-25"), calendar: calendar, date: day)
        #expect(sections.map(\.label) == ["December", "No date"])
        #expect(sections[1].days[0].day == nil)
    }

    @Test func onlyRealDaysCount() {
        #expect(DayGroups.day(ofTitle: "2026-02-31 - No such day", calendar: calendar) == nil)
        #expect(DayGroups.day(ofTitle: "2026-12-2", calendar: calendar) == nil)
        #expect(DayGroups.day(ofTitle: "é026-12-22", calendar: calendar) == nil)
    }

    @Test func titlesThatStartWithADay() {
        for title in ["2026-12-21 - App SLT", "2026-12-21-weeknote", "2026-12-21"] { #expect(DayGroups.startsWithDay(title), "\(title)") }
        for title in ["Post ideas", "2026-13-01 - Forms", "2026-12-00", "2026-12-211", "2026 plans", ""] { #expect(!DayGroups.startsWithDay(title), "\(title)") }
    }

    @Test func aListWithFewNotesToAMonthHasYears() {
        func notes(_ days: [String]) -> [Note] { days.enumerated().map { note("\($0.offset)", at($0.element)) } }
        func suits(_ days: [String]) -> Bool { DayGroups.suitsYears(notes(days), calendar: calendar) { $0.modified } }
        let sparse = ["2026-12-25", "2026-12-24", "2026-12-02", "2026-11-30", "2026-03-01", "2025-12-22", "2025-01-01"]
        #expect(suits(sparse))
        #expect(!suits((1...4).map { "2026-12-0\($0)" } + (1...4).map { "2026-11-0\($0)" })) // Four to a month.
        #expect(!suits(["2026-12-25", "2026-12-02"])) // One heading either way.
        #expect(!suits(["2026-12-25", "2025-12-02"])) // As many years as months.
        #expect(!suits([]))
        let sections = DayGroups.grouped(notes(sparse), byYear: true, now: at("2026-12-25", 15), calendar: calendar) { $0.modified }
        #expect(sections.map(\.label) == ["Today", "Yesterday", "2026", "2025"])
        #expect(sections.map { $0.days.count } == [1, 1, 3, 2])
        let ahead = DayGroups.grouped(notes(["2027-01-02"]), showsUpcoming: true, byYear: true, now: at("2026-12-25"), calendar: calendar) { $0.modified }
        #expect(ahead.map(\.label) == ["Upcoming, 2027"])
    }
}
