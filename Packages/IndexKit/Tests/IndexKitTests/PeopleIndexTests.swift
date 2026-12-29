import Testing
@testable import IndexKit

struct PeopleIndexTests {
    @Test func peopleAreInOrderUnderTheirLetters() {
        let index = PeopleIndex(names: ["Sam Lee", "ann Cole", "Élodie Park", "Eve Hart", "Jo Park", "张伟"])
        #expect(index.people == ["ann Cole", "Élodie Park", "Eve Hart", "Jo Park", "Sam Lee", "张伟"])
        #expect(index.lettered(by: .name).letters == ["A", "E", "J", "S", "#"])
        #expect(index.lettered(by: .name).starts == ["A": 0, "E": 1, "J": 3, "S": 4, "#": 5])
        #expect(index.others(by: .name).isEmpty)
        #expect(Array(index.lettered(by: .name).names(under: "E")) == ["Élodie Park", "Eve Hart"])
        #expect(Array(index.lettered(by: .name).names(under: "#")) == ["张伟"] && index.lettered(by: .name).names(under: "Q").isEmpty)
    }

    @Test func whatIsPlainlyNoNameComesAfter() {
        let not = ["Housing Institute", "Lettings Team", "The Repairs Review", "example.org", "26258", "@lettings", "Paris / Rome", "ABCD", "How a small town mended all its roofs"]
        let index = PeopleIndex(names: not + ["Sam Lee"])
        #expect(index.people == ["Sam Lee"])
        #expect(Set(index.others(by: .name)) == Set(not))
    }

    @Test(arguments: ["J.R. Lee", "JJ", "Theo Cole", "Jo O’Park", "ann", "Jo Park (aka Josephine)", "Ann-Marie Cole", "Will Serviceman", "Ana Maria de la Cruz Park"])
    func namesAreKept(_ name: String) { #expect(PeopleIndex.looksLikeName(name)) }

    @Test func someoneWithANoteIsAPersonWhateverTheirName() {
        #expect(PeopleIndex(names: ["DESIGN Sam"], known: ["design sam"]).people == ["DESIGN Sam"])
    }

    @Test func thoseNamedMostComeFirst() {
        let index = PeopleIndex(names: ["Ann Cole", "Eve Hart", "Jo Park", "Sam Lee", "Lettings Team", "Housing Institute"],
                                mentions: ["sam lee": 12, "jo park": 3, "ann cole": 3, "lettings team": 40, "housing institute": 1])
        #expect(index.people(by: .mentions) == ["Sam Lee", "Ann Cole", "Jo Park", "Eve Hart"])
        #expect(index.people(by: .name) == ["Ann Cole", "Eve Hart", "Jo Park", "Sam Lee"])
        #expect(index.others(by: .mentions) == ["Lettings Team", "Housing Institute"])
        #expect(index.others(by: .name) == ["Housing Institute", "Lettings Team"])
    }

    @Test func bySurnameThenName() {
        let index = PeopleIndex(names: ["Zoe Cole", "Ann Cole", "Sam de la Cruz", "Ben Park", "Ada", "Lettings Team"])
        #expect(index.people(by: .surname) == ["Ada", "Ann Cole", "Zoe Cole", "Sam de la Cruz", "Ben Park"])
        #expect(index.lettered(by: .surname).starts == ["A": 0, "C": 1, "D": 3, "P": 4])
        #expect(index.others(by: .surname) == ["Lettings Team"])
        #expect(index.surnames["Sam de la Cruz"] == "de la Cruz")
    }

    @Test func aLetterWithNobodyGoesToTheNext() {
        let index = PeopleIndex(names: ["Ann Cole", "Jo Park", "Sam Lee"])
        #expect(index.lettered(by: .name).nearest(to: "J") == "J")
        #expect(index.lettered(by: .name).nearest(to: "K") == "S")
        #expect(index.lettered(by: .name).nearest(to: "Z") == "S")
        #expect(PeopleIndex().lettered(by: .name).nearest(to: "A") == nil)
    }
}
