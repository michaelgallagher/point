import Testing
@testable import VaultKit

struct ShortNamesTests {
    @Test func firstNameAndInitial() {
        let names = ShortNames(people: ["Sam Lee", "Ana de la Cruz"])
        #expect(names.shown("Sam Lee") == "Sam L")
        #expect(names.shown("Ana de la Cruz") == "Ana C")
        #expect(names.shown("Mary-Jane O’Neil") == "Mary-Jane O")
        #expect(names.shown("Élodie Émile Ångström") == "Élodie Å")
    }

    @Test func twoPeopleAlikeKeepTheirFullNames() {
        let names = ShortNames(people: ["Sam Lee", "Sam Long", "sam lee", "Kim Park", "kim park"])
        #expect(names.shown("Sam Lee") == "Sam Lee")
        #expect(names.shown("Sam Long") == "Sam Long")
        // The same person, written two ways.
        #expect(names.shown("Kim Park") == "Kim P")
    }

    @Test func whatIsntAPersonsNameStays() {
        let names = ShortNames()
        for name in ["Sam", "Design team", "App SLT", "GP services team", "2026-01-02 - Sam Lee", "", "Sam (Housing)"] {
            #expect(names.shown(name) == name)
        }
    }
}
