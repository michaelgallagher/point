import Testing
@testable import IndexKit

struct PeopleSuggestionsTests {
    private func named(_ title: String) -> [String] {
        PeopleSuggestions.named(in: title, people: [("Sam Lee", []), ("Priya Shah", ["Pri Shah"]), ("Alex Jones", []), ("Alex Brown", []),
                                                     ("Zoë O’Neill", []), ("May Ward", []), ("Cher", []), ("Ana Maria Cruz", []), ("Ana Maria", [])])
    }

    @Test func fullNames() {
        #expect(named("2026-12-22 - Sam Lee and Priya Shah") == ["Sam Lee", "Priya Shah"])
        #expect(named("sam lee / pri shah") == ["Sam Lee", "Priya Shah"])
        #expect(named("Zoe O'Neill") == ["Zoë O’Neill"])
        #expect(named("Alex Brown’s plan") == ["Alex Brown"])
        #expect(named("Ana Maria Cruz") == ["Ana Maria Cruz"]) // The longest.
        #expect(named("Samuel Leeson") == [])
        #expect(named("Sam Lee, then Sam") == ["Sam Lee"])
    }

    @Test func firstNamesOnlyWhenTheyreOnePersons() {
        #expect(named("Catch-up with Sam") == ["Sam Lee"])
        #expect(named("Sam’s review") == ["Sam Lee"])
        #expect(named("Sam/Priya") == ["Sam Lee", "Priya Shah"])
        #expect(named("Alex") == [])
        #expect(named("Lunch with Cher") == ["Cher"])
        #expect(named("What may change") == [])
        #expect(named("Sam Smith") == []) // Someone else.
        #expect(named("") == [])
    }
}
