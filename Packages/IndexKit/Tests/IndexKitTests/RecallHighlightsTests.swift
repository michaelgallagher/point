import Foundation
import Testing
@testable import IndexKit

struct RecallHighlightsTests {
    let meeting = """
    ---
    type: Meeting
    people: ["[[Sam Lee]]"]
    ---
    Talked through the roadmap. We agreed to drop the beta.

    - [ ] Send Sam the brief
    - [x] Book the room
    - Nothing to see here

    ## Next time
    - Review the numbers
    1. Decide on hiring

    ## Notes
    Long discussion, nothing decided yet.

    ```
    - [ ] not a task, in code
    ```
    **Actions:**
    * [ ] Share the deck
    """

    @Test func findsWhatsWorthSeeingAgain() {
        let found = RecallHighlights(text: meeting)
        // Not "nothing decided yet": that says nothing was.
        #expect(found.lines.map(\.text) == ["Talked through the roadmap. We agreed to drop the beta.",
                                           "Send Sam the brief", "Review the numbers", "Decide on hiring", "Share the deck"])
        #expect(found.lines.map(\.kind) == [.decision, .open, .action, .action, .open])
        #expect(!RecallHighlights.saysDecided("It's yet to be agreed") && !RecallHighlights.saysDecided("Not agreed"))
        #expect(!RecallHighlights.saysDecided("Have we decided there will be an alpha?") && !RecallHighlights.saysDecided("Can be decided on Monday"))
        #expect(RecallHighlights.saysDecided("Agreed: Sam leads") && RecallHighlights.saysDecided("We decided not to ship"))
        #expect(found.open.map(\.text) == ["Send Sam the brief", "Share the deck"])
        // Each line's range is the line itself, to open the note at it.
        let first = found.lines[1]
        #expect((meeting as NSString).substring(with: first.range) == "- [ ] Send Sam the brief")
    }

    @Test func readsHeadingsInTheirUsualForms() {
        #expect(RecallHighlights.heading("## Next steps") == "Next steps")
        #expect(RecallHighlights.heading("**Actions**") == "Actions")
        #expect(RecallHighlights.heading("**Actions:**") == "Actions")
        #expect(RecallHighlights.heading("Action items:") == "Action items")
        #expect(RecallHighlights.heading("#hashtag") == nil)
        #expect(RecallHighlights.heading("We said this: and that") == nil)
        #expect(RecallHighlights.namesActions("For next time") && RecallHighlights.namesActions("TODO"))
        #expect(RecallHighlights.namesActions("Follow-up and next steps") && RecallHighlights.namesActions("Blockers or concerns"))
        #expect(RecallHighlights(text: "## Actions\n-\n- Real one\n").lines.map(\.text) == ["Real one"])
        #expect(!RecallHighlights.namesActions("Notes"))
        // A note with nothing to pick out.
        #expect(RecallHighlights(text: "Just some thoughts.\n\n- a list").isEmpty)
    }

    @Test func gathersWhatsStillOpenNewestFirstOnce() {
        let notes = [
            (id: "2026-12-14 Sam.md", text: "- [ ] Send Sam the brief\n- [ ] Plan the offsite\n"),
            (id: "2026-12-07 Sam.md", text: "- [ ] send Sam the brief.\n- [x] Plan the offsite\n- [ ] Ask about budget\n"),
        ]
        let open = RecallHighlights.stillOpen(in: notes)
        #expect(open.map(\.line.text) == ["Send Sam the brief", "Plan the offsite", "Ask about budget"])
        #expect(open.map(\.noteID) == ["2026-12-14 Sam.md", "2026-12-14 Sam.md", "2026-12-07 Sam.md"])
    }

    @Test func readsMarks() {
        let found = RecallHighlights(text: "- ! Call Sam\n  * ? Who signs it off\n- ~ Drafting the brief\n- ~~dropped~~\n- ! ~~Done already~~\n- [ ] ! Book a room\n- $ An idea\n! Not a list\n- !important")
        #expect(found.lines.map(\.text) == ["Call Sam", "Who signs it off", "Drafting the brief", "Book a room"])
        #expect(found.lines.map(\.kind) == [.marked, .question, .inProgress, .open])
    }

    @Test func marksAreCarriedFromTheNewestOnly() {
        let notes = (1...5).map { (id: "\($0)", text: "- ! Mark \($0)\n- [ ] Box \($0)") }
        #expect(RecallHighlights.stillOpen(in: notes).map(\.line.text) == ["Mark 1", "Box 1", "Mark 2", "Box 2", "Mark 3", "Box 3", "Box 4", "Box 5"])
    }
}
