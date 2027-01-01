import Foundation
import Testing
@testable import VaultKit

private func note(_ id: String) -> Note {
    let name = (id as NSString).lastPathComponent
    return Note(id: id, url: URL(fileURLWithPath: "/vault/\(id)"), title: String(name.dropLast(3)),
                modified: .distantPast, created: .distantPast, isDownloaded: true)
}

struct LinkResolverTests {
    let resolver = LinkResolver(notes: [
        note("Inbox.md"), note("Projects/Imprint.md"), note("Daily/Plan.md"), note("Work/Plan.md"), note("My Note.md"),
    ])

    @Test func byName() {
        #expect(resolver.resolve(wikiTarget: "imprint", from: "Inbox.md")?.id == "Projects/Imprint.md")
        #expect(resolver.resolve(wikiTarget: "Imprint#Goals", from: "Inbox.md")?.id == "Projects/Imprint.md")
        #expect(resolver.resolve(wikiTarget: "Imprint.md", from: "Inbox.md")?.id == "Projects/Imprint.md")
        #expect(resolver.resolve(wikiTarget: "Missing", from: "Inbox.md") == nil)
    }

    @Test func sharedNamesPreferTheSameFolder() {
        #expect(resolver.resolve(wikiTarget: "Plan", from: "Work/Today.md")?.id == "Work/Plan.md")
        #expect(resolver.resolve(wikiTarget: "Work/Plan", from: "Inbox.md")?.id == "Work/Plan.md")
        #expect(resolver.isAmbiguous(title: "plan"))
    }

    @Test func markdownLinks() {
        #expect(resolver.resolve(markdownDestination: "My%20Note.md", from: "Inbox.md")?.id == "My Note.md")
        #expect(resolver.resolve(markdownDestination: "../Inbox.md", from: "Projects/Imprint.md")?.id == "Inbox.md")
        #expect(resolver.resolve(markdownDestination: "https://x.com/a.md", from: "Inbox.md") == nil)
    }
}

struct LinkRewriteTests {
    let renamed = note("Projects/Imprint.md")
    var resolver: LinkResolver { LinkResolver(notes: [renamed, note("Inbox.md"), note("Other/Imprint plan.md")]) }

    private func rewrite(_ text: String, from source: String = "Inbox.md") -> String? {
        LinkUpdater.rewrite(text, in: source, renamed: renamed, newTitle: "Imprint App", resolver: resolver)
    }

    @Test func wikiLinksKeepHeadingsAndAliases() {
        #expect(rewrite("See [[Imprint]], [[imprint#Goals|the goals]] and ![[Imprint]].")
                == "See [[Imprint App]], [[Imprint App#Goals|the goals]] and ![[Imprint App]].")
    }

    @Test func pathsAndExtensionsAreKept() {
        #expect(rewrite("[[Projects/Imprint]] [[Imprint.md]]") == "[[Projects/Imprint App]] [[Imprint App.md]]")
    }

    @Test func markdownLinksKeepTheirEncoding() {
        #expect(rewrite("[a](Projects/Imprint.md#x) [b](<Projects/Imprint.md>)")
                == "[a](Projects/Imprint%20App.md#x) [b](<Projects/Imprint App.md>)")
    }

    @Test func otherLinksAndPlainTextAreUntouched() {
        #expect(rewrite("[[Imprint plan]] and the word Imprint") == nil)
        #expect(rewrite("`[[Imprint]]` in code") == nil)
    }
}

/// From the real vault's phase 2: renames missed every link in frontmatter.
struct FrontmatterLinkTests {
    let renamed = note("Projects/Imprint.md")
    var resolver: LinkResolver { LinkResolver(notes: [renamed, note("Inbox.md"), note("Other/Imprint plan.md")]) }

    @Test func renamesUpdateLinksInFrontmatter() {
        let text = "---\nproject: \"[[Imprint]]\"\npeople:\n  - \"[[Imprint|the app]]\"\n  - \"[[Imprint plan]]\"\n---\nSee [[Imprint]].\n"
        #expect(LinkUpdater.rewrite(text, in: "Inbox.md", renamed: renamed, newTitle: "Imprint App", resolver: resolver)
                == "---\nproject: \"[[Imprint App]]\"\npeople:\n  - \"[[Imprint App|the app]]\"\n  - \"[[Imprint plan]]\"\n---\nSee [[Imprint App]].\n")
    }

    @Test func movesUpdatePathLinksInFrontmatter() {
        let text = "---\nproject: \"[[Projects/Imprint]]\"\nother: \"[[Imprint]]\"\n---\n"
        #expect(LinkUpdater.rewrite(text, in: "Inbox.md", moved: renamed, newID: "Archive/Imprint.md", resolver: resolver)
                == "---\nproject: \"[[Archive/Imprint]]\"\nother: \"[[Imprint]]\"\n---\n")
    }

    @Test func aRenamedNotesLinksToItselfAreUpdated() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("Old.md")
        try Data("See [[Old#Top]].\n".utf8).write(to: url)
        let old = Note(id: "Old.md", url: url, title: "Old", modified: .distantPast, created: .distantPast, isDownloaded: true)
        let renamedURL = try NoteFiles.rename(url, to: "New")
        _ = LinkUpdater.updateLinks(to: old, newTitle: "New", notes: [old])
        #expect(try String(contentsOf: renamedURL, encoding: .utf8) == "See [[New#Top]].\n")
        try? FileManager.default.removeItem(at: root)
    }

    /// Done on its own, at once, so an open note isn't rewritten under what's typed next; the
    /// pass over the vault then finds nothing left to do in it.
    @Test func aRenamedNotesLinksToItselfAreUpdatedAtOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Old.md")
        try Data("See [[Old#Top]] and [[Other]].\n".utf8).write(to: url)
        try Data("Other.\n".utf8).write(to: root.appendingPathComponent("Other.md"))
        let notes = try VaultScanner.scan(root)
        let old = try #require(notes.first { $0.id == "Old.md" })
        let renamedURL = try NoteFiles.rename(url, to: "New")
        try LinkUpdater.updateOwnLinks(of: old, at: renamedURL, resolver: LinkResolver(notes: notes))
        #expect(try String(contentsOf: renamedURL, encoding: .utf8) == "See [[New#Top]] and [[Other]].\n")
        #expect(LinkUpdater.updateLinks(to: old, newTitle: "New", notes: notes).updatedNotes.isEmpty)
    }

    /// A note whose links follow a rename wasn't edited by the user: it keeps its date.
    @Test func linkUpdatesKeepTheLinkingNotesDate() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let oldURL = root.appendingPathComponent("Old.md"), linking = root.appendingPathComponent("Linking.md")
        try Data("Old.\n".utf8).write(to: oldURL)
        try Data("See [[Old]].\n".utf8).write(to: linking)
        let earlier = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: earlier], ofItemAtPath: linking.path)
        let notes = try VaultScanner.scan(root)
        let old = try #require(notes.first { $0.id == "Old.md" })
        _ = try NoteFiles.rename(oldURL, to: "New")
        let result = LinkUpdater.updateLinks(to: old, newTitle: "New", notes: notes)
        #expect(result.updatedNotes == ["Linking.md"])
        #expect(try String(contentsOf: linking, encoding: .utf8) == "See [[New]].\n")
        #expect(try FileManager.default.attributesOfItem(atPath: linking.path)[.modificationDate] as? Date == earlier.addingTimeInterval(1))
    }

    /// A note iCloud hasn't downloaded (only its placeholder is there) can't be checked for
    /// links, so it's reported rather than passed over.
    @Test func notesThatCantBeReadAreReported() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("Old.md")
        try Data("Old.\n".utf8).write(to: url)
        let old = Note(id: "Old.md", url: url, title: "Old", modified: .distantPast, created: .distantPast, isDownloaded: true)
        let evicted = Note(id: "Away.md", url: root.appendingPathComponent("Away.md"), title: "Away",
                           modified: .distantPast, created: .distantPast, isDownloaded: false)
        _ = try NoteFiles.rename(url, to: "New")
        let result = LinkUpdater.updateLinks(to: old, newTitle: "New", notes: [old, evicted])
        #expect(result.unreadNotes == ["Away.md"])
        try? FileManager.default.removeItem(at: root)
    }

    /// A new note getting its first title: notes that can't be read aren't reported, as they
    /// can hardly link to it yet, and every new note brought up a warning.
    @Test func namingANewNoteDoesntReportNotesThatCantBeRead() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let name = "2026-11-10-untitled-213809"
        let url = root.appendingPathComponent(name + ".md"), linking = root.appendingPathComponent("Linking.md")
        try Data("---\ntitle: Books\n---\n".utf8).write(to: url)
        try Data("See [[\(name)|Untitled]].\n".utf8).write(to: linking)
        func note(_ id: String, _ url: URL, _ title: String) -> Note {
            Note(id: id, url: url, title: title, modified: .distantPast, created: .distantPast, isDownloaded: true)
        }
        let new = note(name + ".md", url, "Untitled")
        _ = try NoteFiles.rename(url, to: "books")
        let result = LinkUpdater.updateLinks(to: new, newTitle: "books", notes: [
            new, note("Away.md", root.appendingPathComponent("Away.md"), "Away"), note("Linking.md", linking, "Linking"),
        ], retitling: ("Untitled", "Books"))
        #expect(result.unreadNotes.isEmpty)
        // One that does link to it already still follows.
        #expect(result.updatedNotes == ["Linking.md"])
        #expect(try String(contentsOf: linking, encoding: .utf8) == "See [[books|Books]].\n")
    }
}

struct QuotedValueTests {
    @Test func singleQuotesAreUnescaped() {
        let text = "---\ntitle: 'It''s here'\nother: \"Say \\\"hi\\\"\"\n---\n"
        let frontmatter = Frontmatter.parse(text)!
        #expect(frontmatter.properties[0].values == ["It's here"])
        #expect(frontmatter.properties[1].values == ["Say \"hi\""])
        let edit = frontmatter.edit(setting: "title", to: ["It's there"])
        #expect(edit.1 == "title: 'It''s there'\n")
    }
}

/// A note Point named (`2026-11-09-reviewing-my-job-and-role-2026.md`, titled "Reviewing my
/// job and role, 2026"): a link written as its title made a new note instead of opening it.
struct TitleLinkTests {
    let named = Note(id: "2026-11-09-reviewing-my-job-and-role-2026.md",
                     url: URL(fileURLWithPath: "/vault/2026-11-09-reviewing-my-job-and-role-2026.md"),
                     title: "Reviewing my job and role, 2026", modified: .distantPast, created: .distantPast, isDownloaded: true)
    var resolver: LinkResolver { LinkResolver(notes: [named, note("Inbox.md")]) }

    @Test func linksByTitleFindAPointNamedNote() {
        #expect(resolver.resolve(wikiTarget: "Reviewing my job and role, 2026", from: "Inbox.md")?.id == named.id)
        #expect(resolver.resolve(wikiTarget: "reviewing my job and role, 2026#Goals", from: "Inbox.md")?.id == named.id)
        #expect(resolver.resolve(wikiTarget: "2026-11-09-reviewing-my-job-and-role-2026", from: "Inbox.md")?.id == named.id)
    }

    @Test func aNameWinsOverATitle() {
        let clash = note("Reviewing my job and role, 2026.md")
        let resolver = LinkResolver(notes: [named, clash])
        #expect(resolver.resolve(wikiTarget: "Reviewing my job and role, 2026", from: "Inbox.md")?.id == clash.id)
    }

    @Test func anyNoteIsFoundByItsTitle() {
        let clipped = Note(id: "Clipped.md", url: URL(fileURLWithPath: "/vault/Clipped.md"), title: "Some page: its title",
                           modified: .distantPast, created: .distantPast, isDownloaded: true)
        let resolver = LinkResolver(notes: [clipped])
        #expect(resolver.resolve(wikiTarget: "Some page: its title", from: "Inbox.md")?.id == clipped.id)
        #expect(resolver.resolve(wikiTarget: "Clipped", from: "Inbox.md")?.id == clipped.id)
    }

    @Test func linkTextNamesTheFileAndShowsTheTitle() {
        #expect(LinkResolver.linkText(for: named) == "2026-11-09-reviewing-my-job-and-role-2026|Reviewing my job and role, 2026")
        #expect(LinkResolver.linkText(for: note("Inbox.md")) == "Inbox")
    }

    @Test func retitlingTurnsTitleLinksIntoNamedOnes() {
        let text = "- [[Reviewing my job and role, 2026]]\n- [[Reviewing my job and role, 2026#Goals]]\n- [[2026-11-09-reviewing-my-job-and-role-2026|Reviewing my job and role, 2026]]\n"
        #expect(LinkUpdater.rewrite(text, in: "Inbox.md", renamed: named, newTitle: "2026-11-09-my-role-2026", resolver: resolver,
                                    retitling: ("Reviewing my job and role, 2026", "My role, 2026"))
                == "- [[2026-11-09-my-role-2026|My role, 2026]]\n- [[2026-11-09-my-role-2026#Goals|My role, 2026]]\n- [[2026-11-09-my-role-2026|My role, 2026]]\n")
    }
}
