import Testing
@testable import IndexKit

struct SpecialFoldersTests {
    @Test func aFolderOfOnlyTemplatesAndAttachmentsIsHiddenToo() {
        let folders = ["Extras", "Extras/Templates", "Extras/Images", "Work"]
        #expect(SpecialFolders.hidden(["Extras/Templates", "/Extras/Images/"], among: folders, holding: ["Extras/Templates", "Extras/Images", "Work"])
            == ["Extras", "Extras/Templates", "Extras/Images"])
    }

    @Test func oneWithAnythingElseInItShows() {
        let folders = ["Extras", "Extras/Templates", "Extras/Images", "Extras/Old"]
        // Another folder, though an empty one; a note of its own.
        #expect(SpecialFolders.hidden(["Extras/Templates", "Extras/Images"], among: folders, holding: []) == ["Extras/Templates", "Extras/Images"])
        #expect(SpecialFolders.hidden(["Extras/Templates"], among: ["Extras", "Extras/Templates"], holding: ["Extras"]) == ["Extras/Templates"])
    }

    @Test func upThroughSeveral() {
        #expect(SpecialFolders.hidden(["A/B/T"], among: ["A", "A/B", "A/B/T"], holding: ["A/B/T"]) == ["A", "A/B", "A/B/T"])
    }

    @Test func noneSetOrThere() {
        #expect(SpecialFolders.hidden(["", "Gone", "./images"], among: ["Work", "images"], holding: []).isEmpty)
    }
}
