import Foundation
import Testing
import VaultKit
@testable import IndexKit

struct ListFoldersTests {
    private let move = FolderMove(from: "Work", to: "Day job")

    @Test func aListNotesFoldersFollow() {
        let text = "---\nlist-from: [Work/Posts, \"Workshop\"]\nlist-where:\n  - folder is not Work\n  - status is Work\ntitle: Work\n---\nWork\n"
        #expect(ListDefinition.moving(move, in: text)
                == "---\nlist-from: [Day job/Posts, \"Workshop\"]\nlist-where:\n  - folder is not Day job\n  - status is Work\ntitle: Work\n---\nWork\n")
    }

    @Test func aListBlocksFoldersFollow() {
        let text = "Before 🙂\n\n```list\nfrom: Work\nwhere:\n  - format is Book\nsort: title\n```\n\n```\nfrom: Work\n```\n"
        #expect(ListDefinition.moving(move, in: text)
                == "Before 🙂\n\n```list\nfrom: Day job\nwhere:\n  - format is Book\nsort: title\n```\n\n```\nfrom: Work\n```\n")
    }

    @Test func otherNotesAreLeft() {
        #expect(ListDefinition.moving(move, in: "---\nfrom: Work\ntags: [Work]\n---\n[[Work/Plan]]\n") == nil)
        #expect(ListDefinition.moving(move, in: "---\nlist-from: Workshop\n---\n") == nil)
    }

    @Test func savedFiltersTermsFollow() {
        var settings = SidebarSettings()
        settings.filters = [.init(id: "a", name: "A", terms: ["in:Work", "-in:\"Work/Old posts\"", "topics:Work", "#work", "in:Workshop", "Work"])]
        let did = settings.movingFolder("Work", to: "Day job")
        #expect(did)
        #expect(settings.filters[0].terms == ["in:\"Day job\"", "-in:\"Day job/Old posts\"", "topics:Work", "#work", "in:Workshop", "Work"])
    }
}
