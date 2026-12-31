import AppKit
import Testing
@testable import EditorKit

@MainActor
struct LinkRefreshTests {
    /// What the app knows of the vault, which changes under an open note.
    private final class Vault { var notes: Set<String> = [] }

    /// Which links are fainter, as they lead nowhere.
    private func faint(_ view: MarkdownTextView, _ names: [String]) -> [String] {
        names.filter { name in
            let range = (view.string as NSString).range(of: name)
            let color = view.textStorage!.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor
            return color?.alphaComponent != NSColor.linkColor.alphaComponent
        }
    }

    @Test func linksFollowNotesComingAndGoing() {
        let vault = Vault()
        let view = EditorTestSupport.makeEditor("See [[Garden]].\n\n**Then [[Shed]]**\n\n| A |\n| - |\n| [[Pond]] |\n", height: 300)
        view.wikiLinkExists = { vault.notes.contains($0) }
        let names = ["Garden", "Shed", "Pond"]
        #expect(faint(view, names) == names)
        vault.notes = ["Garden", "Pond"]
        view.refreshLinks()
        #expect(faint(view, names) == ["Shed"])
        vault.notes = ["Shed"]
        view.refreshLinks()
        #expect(faint(view, names) == ["Garden", "Pond"])
    }

    @Test func manyLinksAtOnce() {
        let vault = Vault()
        let names = (100..<150).map { "Note \($0)" }
        let view = EditorTestSupport.makeEditor(names.map { "[[\($0)]]" }.joined(separator: "\n"), height: 300)
        view.wikiLinkExists = { vault.notes.contains($0) }
        #expect(faint(view, names) == names)
        vault.notes = Set(names)
        view.refreshLinks()
        #expect(faint(view, names) == [])
    }

    @Test func refreshingLooksTheSameAsRestylingItAll() {
        let vault = Vault()
        let view = EditorTestSupport.makeEditor("# A [[Garden]]\n\n- [ ] one [[Shed]] #tag\n- two\n\n> quoted [[Pond]]\n> more\n", height: 300)
        view.wikiLinkExists = { vault.notes.contains($0) }
        vault.notes = ["Garden", "Pond"]
        view.refreshLinks()
        let refreshed = NSAttributedString(attributedString: view.textStorage!)
        view.restyleAll()
        #expect(refreshed.isEqual(to: view.textStorage!))
    }

    /// Only the lines that changed: the rest keep their layout, and typing isn't held up.
    @Test func linesWithNoChangedLinkAreLeftAlone() {
        let vault = Vault()
        let view = EditorTestSupport.makeEditor("See [[Garden]].\n\nThen [[Shed]].", height: 300)
        view.wikiLinkExists = { vault.notes.contains($0) }
        let probe = NSAttributedString.Key("test.probe")
        view.textStorage!.addAttribute(probe, value: true, range: NSRange(location: 0, length: view.textStorage!.length))
        view.refreshLinks()
        #expect(view.textStorage!.attribute(probe, at: 2, effectiveRange: nil) != nil)
        vault.notes = ["Shed"]
        view.refreshLinks()
        #expect(view.textStorage!.attribute(probe, at: 2, effectiveRange: nil) != nil)
        #expect(view.textStorage!.attribute(probe, at: (view.string as NSString).range(of: "Then").location, effectiveRange: nil) == nil)
    }
}
