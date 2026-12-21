import Foundation
import VaultKit

/// Putting a note in a collection (a list note), or taking it out, by writing what puts it
/// there: the properties its query asks for, where they can be set without overwriting
/// anything, and otherwise a link in the collection's `list-notes`.
///
/// Adding writes properties only if, once they're written, the note meets the whole query
/// (checked with `ListNewNote.unmet`). It adds a value to a list property (`topics`), sets a
/// property the note doesn't have, and adds a tag; it never changes a value the note already
/// has (`type: Meeting` stays), and never moves the note to another folder. Where that isn't
/// enough, the note is picked by hand instead, which always works.
///
/// Taking out removes the link if the note was picked; otherwise it removes a value from a
/// list property or a tag from the note's properties, only if that's enough to take it out.
/// It never removes a single value (a note's `type`), since that would be a different note.
public enum CollectionMembership {
    /// What adding or taking out writes.
    public enum Change: Equatable, Sendable {
        /// The note's text, with properties set or removed.
        case note(String)
        /// The collection's text, with the link added to `list-notes`, or taken out.
        case collection(String)
    }

    /// Whether a note (by its path in the vault, `Housing/Rent.md`) is picked in a list's
    /// `list-notes`: a link to its name, or to its path.
    public static func isPicked(_ id: Note.ID, in list: ListDefinition) -> Bool {
        list.notes.contains { names(id, $0) }
    }

    /// What putting a note in a collection writes: properties in the note where they do it,
    /// else the note's link in the collection's `list-notes`. `link` is how to link to the
    /// note (`Rent`, or `Housing/Rent` where the name isn't unique). Nil if it's picked already.
    /// `isListProperty` says whether a property holds a list (`topics`), from the vault's types.
    public static func adding(_ id: Note.ID, link: String, noteText: String, to list: ListDefinition,
                              collectionText: String, isListProperty: (String) -> Bool) -> Change? {
        if isPicked(id, in: list) { return nil }
        if list.hasQuery, let text = settingProperties(of: list, in: noteText, folder: FolderTree.folder(of: id), isListProperty: isListProperty) {
            return .note(text)
        }
        return .collection(picking(link, in: collectionText))
    }

    /// What taking a note out of a collection writes: its link removed from `list-notes`, or a
    /// value removed from its properties. Nil if neither can take it out (it's there by a
    /// value Point won't remove, its folder, or a tag in its text).
    public static func removing(_ id: Note.ID, noteText: String, from list: ListDefinition, collectionText: String) -> Change? {
        if isPicked(id, in: list) {
            let collection = unpicking(id, in: collectionText)
            // Still in it by its query: taking the link out isn't enough on its own.
            if !list.hasQuery || !ListNewNote.unmet(list, text: noteText, folder: FolderTree.folder(of: id)).isEmpty {
                return .collection(collection)
            }
            return nil
        }
        guard list.hasQuery, let text = removingProperties(of: list, from: noteText, folder: FolderTree.folder(of: id)) else { return nil }
        return .note(text)
    }

    // MARK: Properties

    /// The note's text with what the list asks set, if that puts it in the list; nil if it
    /// can't (a folder, a value already different, a condition no value meets).
    static func settingProperties(of list: ListDefinition, in text: String, folder: String,
                                  isListProperty: (String) -> Bool) -> String? {
        let unmet = ListNewNote.unmet(list, text: text, folder: folder)
        if unmet.isEmpty { return text } // In it already.
        var edited = text
        // Meeting any: the first that can be set is enough. Meeting all: each that isn't met.
        for condition in unmet {
            if let set = setting(condition, in: edited, isListProperty: isListProperty) {
                edited = set
                if list.matchesAny { break }
            } else if !list.matchesAny {
                return nil
            }
        }
        return ListNewNote.unmet(list, text: edited, folder: folder).isEmpty && edited != text ? edited : nil
    }

    /// The text with a condition met by adding a value, or nil if adding one can't meet it.
    private static func setting(_ condition: ListCondition, in text: String, isListProperty: (String) -> Bool) -> String? {
        guard condition.op == .is else { return nil }
        let subject = condition.subject.lowercased()
        var value = condition.value.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty, subject != "folder", ListDefinition.field(named: subject) == nil else { return nil }
        let isTag = subject == "tag" || subject == "tags"
        if isTag { value = value.trimmingCharacters(in: CharacterSet(charactersIn: "#")) }
        let key = isTag ? "tags" : condition.subject
        let existing = Frontmatter.parse(text)?.properties.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }
        let values = (existing?.values ?? []).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if values.contains(where: { ListNewNote.same($0, value) }) { return text }
        let isList = isTag || existing?.isList == true || isListProperty(key)
        // A single value that's something else stays: changing it would make it another note.
        if !values.isEmpty, !isList { return nil }
        return ListNewNote.setting(existing?.key ?? key, to: values + [value], in: text, isList: isList)
    }

    /// The note's text without what puts it in the list, if taking values out of lists (and
    /// tags) does that; nil if not.
    static func removingProperties(of list: ListDefinition, from text: String, folder: String) -> String? {
        guard ListNewNote.unmet(list, text: text, folder: folder).isEmpty else { return nil } // Not in it.
        var edited = text
        let conditions = list.conditions + list.tags.map { ListCondition("tag", .is, $0) }
        for condition in conditions where condition.op == .is {
            guard let removed = removing(condition, from: edited) else { continue }
            edited = removed
            // Meeting all: one taken away is enough.
            if !ListNewNote.unmet(list, text: edited, folder: folder).isEmpty { return edited }
        }
        return nil
    }

    /// The text with a condition's value taken out of a list property, or nil if it isn't in
    /// one (a single value, or a tag in the text).
    private static func removing(_ condition: ListCondition, from text: String) -> String? {
        let subject = condition.subject.lowercased()
        let isTag = subject == "tag" || subject == "tags"
        let key = isTag ? "tags" : condition.subject
        let value = isTag ? condition.value.trimmingCharacters(in: CharacterSet(charactersIn: "#")) : condition.value
        guard let frontmatter = Frontmatter.parse(text),
              let existing = frontmatter.properties.first(where: { $0.key.caseInsensitiveCompare(key) == .orderedSame }),
              existing.isList || isTag else { return nil }
        let kept = existing.values.filter { !ListNewNote.same($0, value) }
        guard kept.count < existing.values.count else { return nil }
        let edit = kept.isEmpty ? frontmatter.edit(removing: existing.key) : frontmatter.edit(setting: existing.key, to: kept, isList: true)
        guard let edit else { return nil }
        return (text as NSString).replacingCharacters(in: edit.0, with: edit.1)
    }

    // MARK: Picked by hand

    /// The collection's text with `[[link]]` added at the end of its `list-notes`.
    static func picking(_ link: String, in text: String) -> String {
        let existing = Frontmatter.parse(text)?.properties.first { $0.key.lowercased() == ListDefinition.Key.notes }
        let values = (existing?.values ?? []).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return ListNewNote.setting(existing?.key ?? ListDefinition.Key.notes, to: values + ["[[\(link)]]"], in: text, isList: true)
    }

    /// The collection's text without links to the note in its `list-notes`. Kept, empty, if
    /// nothing else is left, so the note stays a list.
    static func unpicking(_ id: Note.ID, in text: String) -> String {
        guard let existing = Frontmatter.parse(text)?.properties.first(where: { $0.key.lowercased() == ListDefinition.Key.notes }) else { return text }
        let kept = existing.values.filter { !names(id, $0) }
        guard kept.count < existing.values.count else { return text }
        return ListNewNote.setting(existing.key, to: kept, in: text, isList: true)
    }

    /// A list note's text with the link to one note moved in its `list-notes`, to just before
    /// the link to another (or to the end, with no other): how the sidebar's collections are
    /// reordered by dragging, in the Collections note. Every other link stays as and where it
    /// is. Nil if there's no link to the note, or it's there already.
    public static func moving(_ id: Note.ID, before target: Note.ID?, in text: String) -> String? {
        guard let existing = Frontmatter.parse(text)?.properties.first(where: { $0.key.lowercased() == ListDefinition.Key.notes }),
              let from = existing.values.firstIndex(where: { names(id, $0) }) else { return nil }
        var values = existing.values
        let moved = values.remove(at: from)
        let to = target.flatMap { target in values.firstIndex { names(target, $0) } } ?? values.endIndex
        values.insert(moved, at: to)
        guard values != existing.values else { return nil }
        return ListNewNote.setting(existing.key, to: values, in: text, isList: true)
    }

    /// Whether a link names the note: its name (in any folder), or its path.
    static func names(_ id: Note.ID, _ link: String) -> Bool {
        let path = NoteQuery.pickedPath(link).lowercased()
        guard !path.isEmpty else { return false }
        let notePath = (id.lowercased().hasSuffix(".md") ? String(id.dropLast(3)) : id).lowercased()
        return notePath == path || notePath.hasSuffix("/" + path)
    }
}
