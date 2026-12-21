import Foundation
import Testing
@testable import IndexKit
@testable import VaultKit

struct FolderRulesTests {
    let rules = FolderRules(
        archive: ["Archive"],
        renames: [FolderRules.Rename(property: "type", from: "Blog post", to: "Blog")],
        folders: [
            FolderRules.Folder(folder: "Work", add: ["topics": ["[[Work]]"]]),
            FolderRules.Folder(folder: "Work/Hiring", add: ["topics": ["[[Recruitment]]"]]),
            FolderRules.Folder(folder: "Work/Reference", set: ["type": "Reference"]),
            FolderRules.Folder(folder: "Work/Projects", addLinked: FolderRules.Linked(property: "topics", type: "Project")),
            FolderRules.Folder(folder: "Blog", set: ["status": "draft"]),
            FolderRules.Folder(folder: "Blog/Ideas", set: ["status": "idea"]),
            FolderRules.Folder(folder: "Personal", add: ["topics": ["[[Personal]]"]], inherits: false),
            FolderRules.Folder(folder: "Personal/Travel", add: ["topics": ["[[Travel]]"]]),
        ])

    @Test func addsToEveryNoteInsideAFolder() {
        let result = rules.changes(to: "Work/Hiring/Ads/Designer.md", text: "---\ntopics:\n  - \"[[Design]]\"\n---\n# Designer\n")
        #expect(result.text == "---\ntopics:\n  - \"[[Design]]\"\n  - \"[[Work]]\"\n  - \"[[Recruitment]]\"\n---\n# Designer\n")
        #expect(result.changes.map(\.values) == [["[[Work]]"], ["[[Recruitment]]"]])
        // A note with no properties gets them, its text after them as it was.
        let bare = rules.changes(to: "Work/Plan.md", text: "Plan for the week.\n")
        #expect(bare.text == "---\ntopics:\n  - \"[[Work]]\"\n---\nPlan for the week.\n")
        #expect(bare.problem == nil)
        // Already there, in any case or as a link: nothing.
        #expect(rules.changes(to: "Work/Plan.md", text: "---\ntopics: [\"[[work]]\"]\n---\n").changes.isEmpty)
        // Not in the folder (only named like it): nothing.
        #expect(rules.changes(to: "Workshop/Plan.md", text: "Text").changes.isEmpty)
    }

    @Test func aTopicCanStopAtTheFolderOwnNotes() {
        #expect(rules.changes(to: "Personal/Clothes.md", text: "Text").text == "---\ntopics:\n  - \"[[Personal]]\"\n---\nText")
        #expect(rules.changes(to: "Personal/Travel/Berlin.md", text: "Text").text == "---\ntopics:\n  - \"[[Travel]]\"\n---\nText")
    }

    @Test func setsOnlyTheFolderOwnNotesAndNeverOverwrites() {
        #expect(rules.changes(to: "Blog/Post.md", text: "---\ntype: Blog\n---\n").text == "---\ntype: Blog\nstatus: draft\n---\n")
        // A folder inside has its own (or none): the outer folder's isn't inherited.
        #expect(rules.changes(to: "Blog/Ideas/Idea.md", text: "Text").text == "---\nstatus: idea\n---\nText")
        #expect(rules.changes(to: "Blog/Archive/Old.md", text: "Text").changes.isEmpty)
        // A different value stays, and is reported.
        let kept = rules.changes(to: "Blog/Post.md", text: "---\nstatus: published\n---\n")
        #expect(kept.text == "---\nstatus: published\n---\n")
        #expect(kept.changes == [FolderRules.Change(kind: .kept, property: "status", values: ["published"], detail: "not set to draft")])
        // An empty value is filled in, where it's written.
        #expect(rules.changes(to: "Work/Reference/Links.md", text: "---\ntype:\nsource: x\n---\n").text
                == "---\ntype: Reference\nsource: x\ntopics:\n  - \"[[Work]]\"\n---\n")
    }

    @Test func renamesValuesEverywhere() {
        let result = rules.changes(to: "Templates/Post.md", text: "---\ntype: Blog post\ndate:\n---\nBody")
        #expect(result.text == "---\ntype: Blog\ndate:\n---\nBody")
        #expect(result.changes.first?.kind == .renamed)
        #expect(rules.changes(to: "Templates/Post.md", text: "---\ntype: Blog posts\n---\n").changes.isEmpty)
    }

    @Test func addsLinkedNotesOfAType() {
        let types = ["Native app": "Project", "Sam Lee": "Person"]
        let text = "---\ntype: Meeting\n---\nAbout [[Native app|the app]] with [[Sam Lee]], and [[Native app]] again.\n"
        let result = rules.changes(to: "Work/Projects/Kick-off.md", text: text) { types[$0] }
        #expect(result.text == "---\ntype: Meeting\ntopics:\n  - \"[[Work]]\"\n  - \"[[Native app]]\"\n---\nAbout [[Native app|the app]] with [[Sam Lee]], and [[Native app]] again.\n")
        // Only the folder's own notes.
        #expect(rules.changes(to: "Work/Projects/Old/Kick-off.md", text: text) { types[$0] }.changes.count == 1)
    }

    @Test func archiveFoldersAreArchivedAndLeftAlone() {
        #expect(rules.isArchived("Work/Archive/2024-01-01 - Meeting.md"))
        #expect(rules.isArchived("Blog/archive/Old.md"))
        #expect(!rules.isArchived("Work/Archived ideas.md"))
        // Its area's rules still apply.
        #expect(rules.changes(to: "Work/Archive/Old.md", text: "Text").changes.map(\.property) == ["topics"])
    }

    @Test func readsFromJSON() throws {
        let json = #"{"archive":["Archive"],"renames":[{"property":"type","from":"Blog post","to":"Blog"}],"folders":[{"folder":"Work","add":{"topics":["[[Work]]"]}},{"folder":"Blog","set":{"status":"draft"}}]}"#
        let read = try FolderRules(json: Data(json.utf8))
        #expect(read.folders.count == 2)
        #expect(read.folders[1].set == ["status": "draft"])
    }
}
