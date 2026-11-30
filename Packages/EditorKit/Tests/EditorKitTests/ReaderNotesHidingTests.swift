import AppKit
import Testing
@testable import EditorKit

@MainActor
struct ReaderNotesHidingTests {
    @Test func notesHideWhileShownElsewhere() {
        let text = "---\ntype: Media\n---\nMy note.\n\n==---- Text ----==\n\nThe article."
        let view = EditorTestSupport.makeEditor(text, height: 300)
        view.readingDivider = "==---- Text ----=="
        view.setLook(reading: true, typography: view.typography, isSerif: false, maxTextWidth: 600, hidesNotes: true)
        let ns = text as NSString
        #expect(view.isHidden(ns.range(of: "My note").location))
        #expect(view.isHidden(ns.range(of: "==---- Text").location + 2))
        #expect(!view.isHidden(ns.range(of: "The article").location))
        view.setLook(reading: true, typography: view.typography, isSerif: false, maxTextWidth: 600, hidesNotes: false)
        #expect(!view.isHidden(ns.range(of: "My note").location))
    }
}
