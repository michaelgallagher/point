import Foundation
import VaultKit

/// What's typed in a list's filter field, read as words and a few short terms:
/// - plain words are looked for in the title, the text and the properties (`service design`;
///   quotes keep a phrase together, `"org design"`): see `text`;
/// - `#tag`, with the tags nested under it;
/// - `property:value`, a property containing the value (`topics:"service design"`,
///   `format:book`), only for a property the vault has; else it's plain words, so a title
///   like `Re: plans` still matches;
/// - `property=value`, a property that is exactly the value (`topics=Design` and not `Service
///   design`): what picking a value writes;
/// - `property>value` and `property<value`, for numbers and dates (`published>2020`);
/// - `has:property`, given a value; `in:folder`; `title:`, `folder:` and `tag:` as facts;
/// - `is:unread` and `is:read`, by each kind's `read` property (worked out by the app);
/// - `@today`, `@yesterday`, `@thisweek`, `@thismonth`, `@thisyear`, `@7d`: edited then;
/// - `-` before any of these turns it round (`-#draft`, `-has:read`, `-invoice`: without that
///   word anywhere).
/// Terms for different things all apply; two or more for the same property (`status:draft
/// status:idea`), or two or more tags, are either one, unless `all:status` (or `all:tags`)
/// says a note must have every one.
/// `tags=design` finds notes that have the tag in their properties, which are about it; `#design`
/// those that mention it in their text too. Either finds what's nested in design, where the
/// vault's tags are in a tree (see `TopicTree`): `nested` says what is.
/// A term half typed (`#`, `topics:`) is left out, so the list doesn't empty while it's typed.
public struct FilterText: Equatable, Sendable {
    /// The plain words, as typed, joined by single spaces: matched against titles.
    public var words: String
    /// The same with any quotes left in, as the index is asked for them.
    private var written: String
    /// What the terms ask the index.
    public var filters: [NoteQuery.Filter]
    /// `is:unread` (true) or `is:read` (false), when given.
    public var unread: Bool?

    /// Whether there's anything beyond plain words.
    public var hasTerms: Bool { !filters.isEmpty || unread != nil }
    public var isEmpty: Bool { words.isEmpty && !hasTerms }

    /// Reads it. `isProperty` says whether the vault has a property by that name (any case), and
    /// `nested` which other values a property's value takes in.
    public init(_ text: String, now: Date = Date(), calendar: Calendar = .current, nested: (_ property: String, _ value: String) -> [String] = { _, _ in [] },
                isProperty: (String) -> Bool) {
        var words: [String] = [], written: [String] = []
        var filters: [NoteQuery.Filter] = []
        // Where a term for the same property (or a tag) went already: a second is "either".
        var alternatives: [String: Int] = [:]
        var unread: Bool?
        let tokens = Self.tokens(text)
        // The properties whose every value is wanted, wherever that's said.
        let wantsAll = Set(tokens.compactMap(Self.propertyMatchingAll).filter { $0 == "tags" || isProperty($0) })
        for token in tokens {
            if let property = Self.propertyMatchingAll(token), wantsAll.contains(property) { continue }
            var body = token
            let negated = body.hasPrefix("-") && body.count > 1
            if negated { body.removeFirst() }
            switch Self.term(body, now: now, calendar: calendar, isProperty: isProperty) {
            case .word where negated && !Fuzzy.words(body).isEmpty:
                filters.append(.not(.text(body)))
            case .word:
                words.append(Self.unquoted(token))
                written.append(token)
            case .partial:
                break
            case .unread(let value):
                unread = negated ? !value : value
            case .filter(var filter):
                if let (property, value, isExact) = Self.reading(body), isExact, let value, case .property(let name, .equals(_)) = filter {
                    let inside = nested(property, value)
                    if !inside.isEmpty { filter = .property(name, .equalsAny([value] + inside)) }
                } else if case .tag(let tag) = filter {
                    let inside = nested("tags", tag)
                    if !inside.isEmpty { filter = .any(([tag] + inside).map { .tag($0) }) }
                }
                if negated {
                    filters.append(.not(filter))
                } else if let key = Self.alternativeKey(body), !wantsAll.contains(key) {
                    if let index = alternatives[key] {
                        if case .any(let some) = filters[index] { filters[index] = .any(some + [filter]) } else { filters[index] = .any([filters[index], filter]) }
                    } else {
                        alternatives[key] = filters.count
                        filters.append(filter)
                    }
                } else {
                    filters.append(filter)
                }
            }
        }
        self.words = words.joined(separator: " ")
        self.written = written.joined(separator: " ")
        self.filters = filters
        self.unread = unread
    }

    /// Whether a title matches the plain words.
    public func matchesTitle(_ title: String) -> Bool {
        words.isEmpty || title.localizedStandardContains(words)
    }

    /// What finds the plain words anywhere in a note: its title, text or properties, in any
    /// order, each the start of a word. Nil with none, or only a letter or two, one at a time:
    /// nearly every note has a word starting with it.
    public var text: NoteQuery.Filter? {
        guard Fuzzy.words(words).contains(where: { $0.count > 1 }) else { return nil }
        return .text(written)
    }

    /// Whether a title has every one of the plain words, in any order: such a note is named
    /// with them, not only one that mentions them.
    public func isInTitle(_ title: String) -> Bool { titleTest()(FoldedTitle(title)) }

    /// A title without its capitals and accents, kept to test again as each letter's typed.
    public struct FoldedTitle: Sendable {
        let text: String
        /// Its words, each after a space.
        let words: String

        public init(_ title: String) {
            text = Self.folded(title)
            words = " " + Fuzzy.words(text).joined(separator: " ")
        }

        static func folded(_ text: String) -> String {
            // (Made native, which is much the quickest to look through.)
            var folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            folded.makeContiguousUTF8()
            return folded
        }
    }

    /// `isInTitle`, for asking of thousands: the words are read once.
    public func titleTest() -> (FoldedTitle) -> Bool {
        let phrase = FoldedTitle.folded(words), starts = Fuzzy.words(phrase).map { " " + $0 }
        return { title in
            title.text.contains(phrase) || (!starts.isEmpty && starts.allSatisfy { title.words.contains($0) })
        }
    }

    // MARK: Reading

    private enum Term {
        case word, partial, unread(Bool), filter(NoteQuery.Filter)
    }

    private static let periods: [String: String] = ["thisweek": "week", "thismonth": "month", "thisyear": "year"]
    private static let facts: Set<String> = ["title", "folder", "tag", "tags", "in", "has", "is"]

    /// What comes between a property and its value.
    private static let marks = ":=<>"

    /// What a term is one of the alternatives for: tags, or a property's values
    /// (`status:draft`); nil for one that narrows on its own (`published>2020`, `@today`).
    /// Tags are the same however they're written (`#soup`, `tags=soup`).
    private static func alternativeKey(_ token: String) -> String? {
        if token.hasPrefix("#") { return "tags" }
        guard let mark = token.firstIndex(where: { marks.contains($0) }), ":=".contains(token[mark]) else { return nil }
        let name = token[..<mark].lowercased()
        return name == "tag" ? "tags" : name
    }

    private static func term(_ token: String, now: Date, calendar: Calendar, isProperty: (String) -> Bool) -> Term {
        if token == "#" || token == "@" { return .partial }
        if token.hasPrefix("#") {
            return .filter(.tag(String(token.dropFirst())))
        }
        if token.hasPrefix("@") {
            return edited(String(token.dropFirst()).lowercased(), now: now, calendar: calendar).map(Term.filter) ?? .word
        }
        // `name:value`, `name=value`, `name>value`, `name<value`: the first of these marks,
        // outside quotes.
        guard let mark = token.firstIndex(where: { marks.contains($0) }), mark != token.startIndex,
              !token[..<mark].contains("\"") else { return .word }
        let name = String(token[..<mark]).lowercased()
        let value = unquoted(String(token[token.index(after: mark)...]))
        let known = facts.contains(name) || isProperty(name)
        guard known else { return .word }
        guard !value.isEmpty else { return .partial }
        switch token[mark] {
        case ">": return .filter(ListCondition(name, .greater, value).filter(now: now, calendar: calendar))
        case "<": return .filter(ListCondition(name, .less, value).filter(now: now, calendar: calendar))
        // (A tag in the properties, not one in the text too.)
        case "=" where name == "tags": return .filter(.property(name, .equals(value.trimmingCharacters(in: CharacterSet(charactersIn: "#")))))
        case "=" where !facts.contains(name): return .filter(ListCondition(name, .is, value).filter(now: now, calendar: calendar))
        default: break
        }
        switch name {
        case "is":
            switch value.lowercased() {
            case "unread": return .unread(true)
            case "read": return .unread(false)
            default: return .partial
            }
        case "has": return .filter(ListCondition(value, .isSet).filter(now: now, calendar: calendar))
        case "in", "folder": return .filter(.folder(ListDefinition.folderName(value)))
        case "tag", "tags": return .filter(.tag(value.trimmingCharacters(in: CharacterSet(charactersIn: "#"))))
        default: return .filter(ListCondition(name, .contains, value).filter(now: now, calendar: calendar))
        }
    }

    /// `@today` and the rest: notes edited then.
    private static func edited(_ word: String, now: Date, calendar: Calendar) -> NoteQuery.Filter? {
        let condition: ListCondition
        switch word {
        case "today":
            condition = ListCondition("date edited", .inLastDays, "1")
        case "yesterday":
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) else { return nil }
            let day = NoteNames.day(yesterday, calendar: calendar)
            condition = ListCondition("date edited", .between, "\(day) and \(day)")
        default:
            if let period = periods[word] {
                condition = ListCondition("date edited", .thisPeriod, period)
            } else if word.hasSuffix("d"), let days = Int(word.dropLast()), days > 0 {
                condition = ListCondition("date edited", .inLastDays, String(days))
            } else {
                return nil
            }
        }
        return condition.filter(now: now, calendar: calendar)
    }

    /// Split at spaces outside quotes.
    public static func tokens(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var quoted = false
        for character in text {
            if character == "\"" { quoted.toggle() }
            if character.isWhitespace, !quoted {
                if !current.isEmpty { tokens.append(current) }
                current = ""
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    private static func unquoted(_ text: String) -> String {
        text.replacingOccurrences(of: "\"", with: "")
    }

    /// A term as it should be once a folder's moved: `in:Work` (or `folder:`, or with `-`) names
    /// its new path. Any other is as it was.
    public static func moving(_ move: FolderMove, in term: String) -> String {
        guard let mark = term.firstIndex(where: { marks.contains($0) }), ":=".contains(term[mark]),
              ["in", "folder", "-in", "-folder"].contains(term[..<mark].lowercased()),
              let new = move.path(ListDefinition.folderName(unquoted(String(term[term.index(after: mark)...])))) else { return term }
        return term[...mark] + (new.contains(" ") ? "\"\(new)\"" : new)
    }
}

// MARK: Suggesting

extension FilterText {
    /// Whether what's being typed at the end of a field is a filter, to choose from a list
    /// (`#`, `@`, `status:`, or any with `-` before it), rather than words to find notes with.
    public static func isChoosing(_ text: String, isProperty: (String) -> Bool) -> Bool {
        guard let last = text.last, let word = tokens(text).last else { return false }
        // Finished by a space, unless that's inside quotes.
        guard !last.isWhitespace || !word.count(where: { $0 == "\"" }).isMultiple(of: 2) else { return false }
        let body = word.hasPrefix("-") ? word.dropFirst() : word[...]
        if let first = body.first, "#@".contains(first) { return true }
        guard let colon = body.firstIndex(of: ":"), colon != body.startIndex else { return false }
        return isProperty(String(body[..<colon]))
    }

    /// What's being typed at the end of a field, to suggest for: its last few plain words
    /// together, longest first, then fewer (`with service design`, `service design`, `design`),
    /// each with how many words it is. A term (`#work`) ends them. A space after a word doesn't
    /// put it away: there may be more to come (`line `, of `Line management`).
    public static func phrases(endingIn text: String, most: Int = 4) -> [(phrase: String, words: Int)] {
        let last = tokens(text).reversed().prefix(most).prefix { token in !token.contains { marks.contains($0) || "#@\"".contains($0) } && !token.hasPrefix("-") }
        return (0..<last.count).reversed().map { (last.prefix($0 + 1).reversed().joined(separator: " "), $0 + 1) }
    }

    /// How well a value matches what's typed, 0 best: all of it, its start, the start of a word
    /// in it, any part of it, or each word somewhere (`management line`). Nil if it doesn't.
    public static func rank(_ value: String, typed: String) -> Int? {
        func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let value = plain(value), typed = plain(typed)
        if typed.isEmpty { return 2 }
        if value == typed { return 0 }
        if value.hasPrefix(typed) { return 1 }
        if value.contains(" " + typed) || value.contains("/" + typed) || value.contains("-" + typed) { return 2 }
        if value.contains(typed) { return 3 }
        let words = Fuzzy.words(typed), within = Fuzzy.words(value)
        return words.count > 1 && words.allSatisfy { word in within.contains { $0.hasPrefix(word) } } ? 4 : nil
    }
}

// MARK: Terms as tokens

extension FilterText {
    /// The terms a field's typed text holds, each as written, and the plain words left.
    /// For turning what's typed into tokens: the last word, still being typed, stays text
    /// unless `finished`.
    public static func splitting(_ text: String, finished: Bool, isProperty: (String) -> Bool) -> (terms: [String], rest: String) {
        var parts = tokens(text)
        let open = !finished && !(text.last?.isWhitespace ?? true) ? parts.popLast() : nil
        var terms: [String] = []
        var words: [String] = []
        for part in parts {
            let read = FilterText(part, isProperty: isProperty)
            let isMatchingAll = propertyMatchingAll(part).map { $0 == "tags" || isProperty($0) } ?? false
            if read.hasTerms || isMatchingAll { terms.append(part) } else if !read.words.isEmpty { words.append(part) }
        }
        var rest = words.joined(separator: " ")
        if let open { rest += (rest.isEmpty ? "" : " ") + open }
        else if !rest.isEmpty { rest += " " }
        return (terms, rest)
    }

    /// `topics:design`, or `topics:"service design"`: a property containing a value.
    public static func term(property: String, value: String) -> String {
        let value = value.replacingOccurrences(of: "\"", with: "")
        return property.lowercased() + ":" + (value.contains(where: \.isWhitespace) ? "\"\(value)\"" : value)
    }

    /// `topics=design`, or `topics="service design"`: a property that is exactly a value.
    public static func term(property: String, is value: String) -> String {
        let value = value.replacingOccurrences(of: "\"", with: "")
        return property.lowercased() + "=" + (value.contains(where: \.isWhitespace) ? "\"\(value)\"" : value)
    }

    /// `-has:topics`: without a property.
    public static func term(without property: String) -> String { "-has:" + property.lowercased() }

    /// `all:topics`: notes must have every value picked of a property, not any of them.
    public static func term(matchingAll property: String) -> String { "all:" + property.lowercased() }

    /// The property an `all:` term is about; nil for any other term.
    public static func propertyMatchingAll(_ term: String) -> String? {
        guard term.lowercased().hasPrefix("all:"), term.count > 4 else { return nil }
        let name = term.dropFirst(4).lowercased()
        return name == "tag" ? "tags" : canWrite(property: name) ? name : nil
    }

    /// The terms without any `all:` that has fewer than two values to apply to.
    public static func withoutIdleMatchingAll(_ terms: [String]) -> [String] {
        terms.filter { term in
            guard let property = propertyMatchingAll(term) else { return true }
            return terms.count { picked($0).map { $0.property == property && $0.value != nil } ?? false } > 1
        }
    }

    /// What a term says of a property: the value it is or contains, or nil for not having it
    /// (`-has:topics`). Nil for a term about anything else, or one that leaves notes out.
    public static func reading(_ term: String) -> (property: String, value: String?, isExact: Bool)? {
        if term.lowercased().hasPrefix("-has:") { return (String(term.dropFirst(5)).lowercased(), nil, true) }
        guard !term.hasPrefix("-"), !term.hasPrefix("#"), !term.hasPrefix("@"), propertyMatchingAll(term) == nil,
              let mark = term.firstIndex(where: { marks.contains($0) }), ":=".contains(term[mark]) else { return nil }
        let name = term[..<mark].lowercased()
        guard !name.isEmpty, !facts.contains(name) || (name == "tags" && term[mark] == "=") else { return nil }
        return (name, unquoted(String(term[term.index(after: mark)...])), term[mark] == "=")
    }

    /// What a term picks of a property: as `reading`, and a tag typed as `#soup` is one of `tags`.
    public static func picked(_ term: String) -> (property: String, value: String?)? {
        if term.hasPrefix("#") { return term.count > 1 ? ("tags", String(term.dropFirst())) : nil }
        return reading(term).map { ($0.property, $0.value) }
    }

    /// What several values picked of a property say together: `Draft`, `Idea or draft`, `A, B and C`,
    /// or with room for only some of them, `A or 3 others`.
    public static func summary(of names: [String], matchingAll: Bool, showing: Int) -> String {
        let joiner = matchingAll ? " and " : " or ", left = names.count - showing
        guard left > 0 else { return names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + joiner + names[names.count - 1] }
        return names.prefix(showing).joined(separator: ", ") + joiner + (left == 1 ? "1 other" : "\(left) others")
    }

    /// Terms as they're changed from others: `all:tags` is remembered while there's a tag for it
    /// to be about, though with one it changes nothing, and goes with the last. (Typed before
    /// them, it waits.)
    public static func settled(_ terms: [String], after old: [String]) -> [String] {
        guard terms.count < old.count else { return terms }
        return terms.filter { term in
            guard let property = propertyMatchingAll(term) else { return true }
            return terms.contains { picked($0).map { $0.property == property && $0.value != nil } ?? false }
        }
    }

    /// The list whose notes meet these terms, as far as a new note can be made to: in the
    /// folder, with the values and tags asked for. (Where any of
    /// several would do, the first; where all are wanted, all.)
    public static func newNoteList(terms: [String], folder: String) -> ListDefinition {
        var list = ListDefinition()
        if !folder.isEmpty { list.folders = [folder] }
        var seen = Set<String>()
        let wantsAll = Set(terms.compactMap(propertyMatchingAll))
        for term in terms {
            if term.hasPrefix("#"), term.count > 1 {
                if seen.insert("#").inserted || wantsAll.contains("tags") { list.tags.append(String(term.dropFirst())) }
            } else if let (property, value, isExact) = reading(term), isExact, let value,
                      seen.insert(property).inserted || wantsAll.contains(property) {
                if property == "tags" { list.tags.append(value); continue }
                list.conditions.append(ListCondition(property, .is, value))
            }
        }
        return list
    }

    /// `#tag`.
    public static func term(tag: String) -> String { "#" + tag.trimmingCharacters(in: CharacterSet(charactersIn: "#")) }

    /// Whether a property's name can be written in a term (no spaces or marks).
    public static func canWrite(property name: String) -> Bool {
        !name.isEmpty && !name.contains(where: { $0.isWhitespace || ":=<>\"#@-".contains($0) })
    }

    /// Words kept as a term of their own (`TPP`, `service design`), to look for with whatever's
    /// typed next: all of them, in any order. In quotes if they'd read as something else
    /// (`10:30`). Nil without any.
    public static func term(words text: String) -> String? {
        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !Fuzzy.words(words).isEmpty else { return nil }
        // Quotes left open are closed, or they'd take in the next term.
        if words.contains("\"") { return words.count { $0 == "\"" } % 2 == 0 ? words : words + "\"" }
        return words.contains { marks.contains($0) } || "#@-".contains(words.first!) ? "\"\(words)\"" : words
    }

    /// Whether a term is only words, not about a tag, a property or a time.
    public static func isWords(_ term: String) -> Bool {
        let body = term.hasPrefix("-") ? term.dropFirst() : term[...]
        guard let first = body.first else { return false }
        return first == "\"" || (!"#@".contains(first) && !body.contains { marks.contains($0) })
    }

    /// The term turned round: `#draft` and `-#draft`. (Several words are left out together:
    /// `-"service design"`.)
    public static func toggled(_ term: String) -> String {
        if term.hasPrefix("-") { return String(term.dropFirst()) }
        return "-" + (isWords(term) && term.contains(" ") ? "\"\(unquoted(term))\"" : term)
    }

    /// The edited-when terms, in order, with what they say.
    public static let editedTerms: [(term: String, label: String)] = [
        ("@today", "Today"), ("@yesterday", "Yesterday"), ("@thisweek", "This week"),
        ("@thismonth", "This month"), ("@thisyear", "This year"),
    ]

    /// Terms read out together, as they'd be said: `type Meeting or Idea, and #building, and edited
    /// this week`. Values of one property are said together, as either will do (or all, where
    /// that's asked); each different thing is a further "and", so it's plain which is which.
    public static func readout(of terms: [String], capitalised: Bool = false) -> String {
        func said(_ term: String) -> String {
            if isWords(term) {
                return term.hasPrefix("-") ? "not “\(unquoted(String(term.dropFirst())))”" : "“\(unquoted(term))”"
            }
            var label = label(of: term)
            if let colon = label.range(of: ": ") { label.replaceSubrange(colon, with: " ") }
            return label.prefix(1).lowercased() + label.dropFirst()
        }
        var done: Set<String> = [], parts: [String] = []
        for term in terms where propertyMatchingAll(term) == nil {
            guard let (property, value) = picked(term), value != nil else { parts.append(said(term)); continue }
            guard done.insert(property).inserted else { continue }
            let same = terms.filter { picked($0).map { $0.property == property && $0.value != nil } ?? false }
            let isAll = terms.contains { propertyMatchingAll($0) == property }
            // The property's name is said by the first; a tag has only its own.
            let shown = property == TopicTree.property ? same.map(said) : [said(same[0])] + same.dropFirst().compactMap { picked($0)?.value }
            parts.append(summary(of: shown, matchingAll: isAll, showing: shown.count))
        }
        let all = parts.joined(separator: ", and ")
        return capitalised ? all.prefix(1).uppercased() + all.dropFirst() : all
    }

    /// How a token shows a term: `Topics: design`, `Not #draft`, `Edited this week`.
    public static func label(of term: String) -> String {
        if let property = propertyMatchingAll(term) { return "All those " + property }
        let negated = term.hasPrefix("-") && term.count > 1
        let body = negated ? String(term.dropFirst()) : term
        func capitalised(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
        if isWords(term) { return negated ? "Not " + unquoted(body) : body }
        if body.hasPrefix("#") { return negated ? "Not " + body : body }
        if body.hasPrefix("@") {
            let word = String(body.dropFirst()).lowercased()
            let when = editedTerms.first { $0.term == body.lowercased() }?.label.lowercased()
                ?? (word.hasSuffix("d") && Int(word.dropLast()) != nil ? "in the last \(word.dropLast()) days" : word)
            return (negated ? "Not edited " : "Edited ") + when
        }
        guard let mark = body.firstIndex(where: { marks.contains($0) }) else { return term }
        let name = String(body[..<mark]).lowercased()
        let value = unquoted(String(body[body.index(after: mark)...]))
        switch (name, body[mark]) {
        case ("is", _):
            let unread = (value.lowercased() == "unread") != negated
            return unread ? "Unread" : "Read"
        case ("has", _): return (negated ? "Without " : "Has ") + value
        case ("in", _), ("folder", _): return (negated ? "Not in " : "In ") + value
        case ("tag", _), ("tags", _): return (negated ? "Not #" : "#") + value
        case (_, ">"): return capitalised(name) + (negated ? " not after " : " after ") + value
        case (_, "<"): return capitalised(name) + (negated ? " not before " : " before ") + value
        default: return capitalised(name) + ": " + (negated ? "not " : "") + value
        }
    }
}
