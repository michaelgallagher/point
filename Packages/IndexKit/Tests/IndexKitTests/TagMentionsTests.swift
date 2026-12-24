import Testing
@testable import IndexKit

struct TagMentionsTests {
    @Test func saysTheLineATagIsIn() {
        #expect(TagMentions.line(with: "Repairs", in: "---\ntags: [housing]\n---\nHello\n- [ ] Ask **Jo** about #repairs by Friday") == "Ask Jo about #repairs by Friday")
        #expect(TagMentions.line(with: "repairs", in: "Nothing on #repairs-team here") == nil)
        #expect(TagMentions.line(with: "repairs", in: "---\ntags: [repairs]\n---\nNothing here") == nil)
    }

    @Test func saysWhatIsUnderATagOnItsOwn() {
        #expect(TagMentions.line(with: "repairs-team", in: "### #repairs-team\n\n- Short of [[Sam Lee|Sam]] until February") == "Short of Sam until February")
        #expect(TagMentions.line(with: "repairs-team", in: "### #repairs-team\n### #lettings-team\n- No blockers") == nil)
        #expect(TagMentions.line(with: "repairs-team", in: "- #repairs-team\n- #lettings-team\n- Later: ! ask #repairs-team") == "Later: ! ask #repairs-team")
        #expect(TagMentions.line(with: "repairs-team", in: "### #repairs-team\n- ! Short of Sam") == "Short of Sam")
    }

    @Test func saysHowANoteStarts() {
        #expect(TagMentions.opening(of: "---\ndescription: A text message\n---\nHello") == "A text message")
        #expect(TagMentions.opening(of: "---\ntype: Project\n---\n# Repairs by text\n\nMost calls were chasing.\n") == "Most calls were chasing.")
        #expect(TagMentions.opening(of: "See also:\n- [[Forms]]") == "Forms")
        #expect(TagMentions.opening(of: "# Only a heading") == nil)
    }
}
