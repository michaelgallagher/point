import Foundation
import VaultKit

/// A new note for a list ("New book", at the list's foot): made to be in it, from what the
/// list asks of its notes. Its folder is the list's (`list-from`); a `type is …` condition makes
/// it a note of that kind, from the kind's template that best fits the other conditions; each
/// `is` condition sets its property, and `list-tags` its tags. Conditions that can't be met by
/// setting a value (`is not set`, `before`, `has words`) are left to the note, and those it
/// doesn't meet yet are said (`unmet`), so it's no surprise when it isn't in the list.
///
/// A list that takes notes meeting any of its conditions (`list-match: any`) needs only one:
/// its first folder, tag or condition that can be set, and nothing more.
public struct ListNewNote: Equatable, Sendable {
    public struct Value: Equatable, Sendable {
        public var key: String
        public var value: String
    }

    /// The folder it goes in ("" for the vault's top level).
    public var folder: String
    /// The kind it's made as, if the list asks for one.
    public var kind: NoteKinds.Kind?
    /// Properties set to what the list asks, in the list's order (the kind's own property not
    /// among them: `kind` sets it).
    public var values: [Value]
    public var tags: [String]

    public init(list: ListDefinition, kinds: NoteKinds) {
        let typeProperty = kinds.property.lowercased()
        var folder: String?
        var kind: NoteKinds.Kind?
        var values: [Value] = []
        var tags: [String] = []
        // Each thing the list asks that a value can give, in order: folders, tags, conditions.
        var settable: [() -> Void] = []
        if let first = list.folders.first { settable.append { folder = first } }
        for tag in list.tags { settable.append { tags.append(tag) } }
        for condition in list.conditions where condition.op == .is {
            let subject = condition.subject.lowercased()
            let value = condition.value.trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty else { continue }
            switch subject {
            case "folder": settable.append { folder = folder ?? ListDefinition.folderName(value) }
            case "tag", "tags": settable.append { tags.append(value.trimmingCharacters(in: CharacterSet(charactersIn: "#"))) }
            case typeProperty:
                if let found = kinds.kind(named: value) {
                    settable.append { kind = kind ?? found }
                } else {
                    settable.append { values.append(Value(key: condition.subject, value: value)) }
                }
            default:
                // Facts about the note itself (its title, dates) aren't properties to set.
                guard ListDefinition.field(named: subject) == nil else { continue }
                settable.append { values.append(Value(key: condition.subject, value: value)) }
            }
        }
        for set in list.matchesAny ? Array(settable.prefix(1)) : settable { set() }
        self.folder = folder ?? kind?.folder ?? ""
        self.kind = kind
        self.values = values
        self.tags = tags
    }

    /// What its button says: "New book" for a list of `format is Book`, "New meeting" for one of
    /// meetings, else "New note".
    public var buttonTitle: String {
        let format = values.first { $0.key.lowercased() == "format" }?.value
        guard let name = format ?? kind?.name else { return "New note" }
        return "New " + Self.lowercasedName(name)
    }

    /// A kind or format's name as it reads mid-sentence: "Book" is "book", "UCD review" stays.
    static func lowercasedName(_ name: String) -> String {
        let link = ListDefinition.folderName(name) // `[[Book]]` is "Book".
        guard let first = link.first, first.isUppercase else { return link }
        let word = link.prefix { !$0.isWhitespace }
        // An acronym keeps its capitals.
        if word.count > 1, word.allSatisfy({ $0.isUppercase || !$0.isLetter }) { return link }
        return first.lowercased() + link.dropFirst()
    }

    /// Of a kind's templates (their text), the one that agrees with most of the values it sets
    /// (a Book template, for `format is Book`), the first if none does better. Nil if there are none.
    public func bestTemplate(among texts: [String]) -> Int? {
        guard !texts.isEmpty else { return nil }
        var best = 0, bestScore = -1
        for (index, text) in texts.enumerated() {
            let properties = Frontmatter.parse(text)?.properties ?? []
            let score = values.filter { wanted in
                properties.contains { $0.key.caseInsensitiveCompare(wanted.key) == .orderedSame
                    && $0.values.contains { Self.same($0, wanted.value) } }
            }.count
            if score > bestScore { (best, bestScore) = (index, score) }
        }
        return best
    }

    /// The note's text, from a template filled in (or nothing): its kind set (as a note of the
    /// kind always is), then each value, over what the template has, and its tags. `isList`
    /// says which properties are written as lists even with one value (as the vault's are).
    public func text(from rendered: String = "", kinds: NoteKinds, isList: (String) -> Bool = { _ in false }) -> String {
        var text = kind.map { kinds.text(for: $0, from: rendered) } ?? rendered
        // Two asked of one property (`topics is Housing`, `topics is Repairs`) are both given.
        var set = Set<String>()
        for value in values where set.insert(value.key.lowercased()).inserted {
            let all = values.filter { $0.key.caseInsensitiveCompare(value.key) == .orderedSame }.map(\.value)
            text = Self.setting(value.key, to: all, in: text, isList: isList(value.key) ? true : nil)
        }
        if !tags.isEmpty {
            let existing = Frontmatter.parse(text)?.properties.first { $0.key.lowercased() == "tags" }
            var all = existing?.values.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? []
            for tag in tags where !all.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) { all.append(tag) }
            text = Self.setting(existing?.key ?? "tags", to: all, in: text, isList: true)
        }
        return text
    }

    /// Sets a property in a note's text (its key as the note writes it, in any case), adding
    /// frontmatter if it has none.
    static func setting(_ key: String, to values: [String], in text: String, isList: Bool? = nil) -> String {
        guard let frontmatter = Frontmatter.parse(text) else {
            return Frontmatter.edit(adding: key, values: values, isList: isList ?? (values.count > 1)).1 + text
        }
        let written = frontmatter.properties.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.key ?? key
        // A template's blank `format:` is written as a single value: kept so.
        let (range, replacement) = frontmatter.edit(setting: written, to: values, isList: isList)
        return (text as NSString).replacingCharacters(in: range, with: replacement)
    }

    /// The list's conditions a note with this text, in `folder`, doesn't meet yet: none if it's
    /// in the list. For a list that takes notes meeting any condition, all of them if it meets
    /// none. Dates and numbers are only looked for (a `read between …` note needs a `read`), and
    /// facts about the note itself (its title, when it was made) taken as met.
    public static func unmet(_ list: ListDefinition, text: String, folder: String) -> [ListCondition] {
        let properties = Frontmatter.parse(text)?.properties ?? []
        let tags = Set(((properties.first { $0.key.lowercased() == "tags" }?.values ?? []) + NoteTags.tags(in: text)).map { $0.lowercased() })
        func values(of key: String) -> [String] {
            (properties.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.values ?? [])
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        func inFolder(_ name: String) -> Bool {
            let wanted = ListDefinition.folderName(name).lowercased()
            let lowered = folder.lowercased()
            return wanted.isEmpty || lowered == wanted || lowered.hasPrefix(wanted + "/")
        }
        func meets(_ condition: ListCondition) -> Bool {
            let subject = condition.subject.lowercased()
            if subject == "folder" {
                switch condition.op {
                case .is: return inFolder(condition.value)
                case .isNot: return !inFolder(condition.value)
                default: return true
                }
            }
            if subject == "tag" || subject == "tags" {
                let tag = condition.value.trimmingCharacters(in: CharacterSet(charactersIn: "#")).lowercased()
                switch condition.op {
                case .is: return tags.contains(tag)
                case .isNot: return !tags.contains(tag)
                default: return true
                }
            }
            if ListDefinition.field(named: subject) != nil { return true }
            let found = values(of: condition.subject)
            switch condition.op {
            case .is: return found.contains { same($0, condition.value) }
            case .isNot: return !found.contains { same($0, condition.value) }
            case .isSet: return !found.isEmpty
            case .isNotSet: return found.isEmpty
            case .isEmpty: return properties.contains { $0.key.caseInsensitiveCompare(condition.subject) == .orderedSame } && found.isEmpty
            case .contains: return found.contains { $0.localizedCaseInsensitiveContains(condition.value) }
            case .linksTo: return text.localizedCaseInsensitiveContains("[[" + ListDefinition.folderName(condition.value))
            case .hasWords: return condition.value.split(separator: " ").allSatisfy { text.localizedCaseInsensitiveContains($0) }
            case .less, .greater, .before, .after, .between, .thisPeriod, .inLastDays, .inNextDays: return !found.isEmpty
            }
        }
        var unmet = list.conditions.filter { !meets($0) }
        if !list.folders.isEmpty, !list.folders.contains(where: inFolder) {
            unmet.insert(ListCondition("folder", .is, list.folders[0]), at: 0)
        }
        if !list.tags.isEmpty, !list.tags.contains(where: { tags.contains($0.lowercased()) }) {
            unmet.insert(ListCondition("tag", .is, list.tags[0]), at: 0)
        }
        if list.matchesAny {
            let all = list.conditions.count + (list.folders.isEmpty ? 0 : 1) + (list.tags.isEmpty ? 0 : 1)
            return unmet.count < all ? [] : unmet
        }
        return unmet
    }

    /// Two values alike, in any case, a link (`[[Book]]`) as its name.
    static func same(_ a: String, _ b: String) -> Bool {
        ListDefinition.folderName(a.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))).caseInsensitiveCompare(
            ListDefinition.folderName(b.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")))) == .orderedSame
    }
}
