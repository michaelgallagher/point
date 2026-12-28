import Testing
@testable import IndexKit

struct SurnameTests {
    @Test(arguments: [
        ("Sam Lee", "Lee"), ("Sam de la Cruz", "de la Cruz"), ("John von Neumann", "von Neumann"), ("Ursula K Le Guin", "Le Guin"),
        ("Vincent van der Berg", "van der Berg"), ("Jo O'Park", "O'Park"), ("Ann Smith-Cole", "Smith-Cole"), ("Sam Lee Jr.", "Lee"),
        ("Dr Ann Cole", "Cole"), ("Jo Park (aka Josephine)", "Park"), ("Lee, Sam", "Lee"), ("sam lee", "lee"), ("张伟", "张"),
        // Those the system reads backwards.
        ("Ludwig van Beethoven", "van Beethoven"), ("J.R. Lee", "Lee"),
        // Only one name.
        ("Sam", "Sam"),
    ])
    func surnames(_ name: String, _ surname: String) { #expect(SurnameReader().surname(of: name) == surname) }
}
