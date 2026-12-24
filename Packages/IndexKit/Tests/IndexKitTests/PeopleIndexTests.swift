import Testing
@testable import IndexKit

struct PeopleIndexTests {
    @Test func peopleAreInOrderUnderTheirLetters() {
        let index = PeopleIndex(names: ["Sam Lee", "ann Cole", "Élodie Park", "Eve Hart", "Jo Park", "张伟"])
        #expect(index.people == ["ann Cole", "Élodie Park", "Eve Hart", "Jo Park", "Sam Lee", "张伟"])
        #expect(index.letters == ["A", "E", "J", "S", "#"])
        #expect(index.others.isEmpty)
    }

    @Test func whatIsPlainlyNoNameComesAfter() {
        let not = ["Housing Institute", "Lettings Team", "The Repairs Review", "example.org", "26258", "@lettings", "Paris / Rome", "ABCD"]
        let index = PeopleIndex(names: not + ["Sam Lee"])
        #expect(index.people == ["Sam Lee"])
        #expect(Set(index.others) == Set(not))
    }

    @Test(arguments: ["J.R. Lee", "JJ", "Theo Cole", "Jo O’Park", "ann", "Jo Park (aka Josephine)", "Ann-Marie Cole", "Will Serviceman"])
    func namesAreKept(_ name: String) { #expect(PeopleIndex.looksLikeName(name)) }

    @Test func someoneWithANoteIsAPersonWhateverTheirName() {
        #expect(PeopleIndex(names: ["DESIGN Sam"], known: ["design sam"]).people == ["DESIGN Sam"])
    }

    @Test func aLetterWithNobodyGoesToTheNext() {
        let index = PeopleIndex(names: ["Ann Cole", "Jo Park", "Sam Lee"])
        #expect(index.nearest(to: "J") == "J")
        #expect(index.nearest(to: "K") == "S")
        #expect(index.nearest(to: "Z") == "S")
        #expect(PeopleIndex().nearest(to: "A") == nil)
    }
}
