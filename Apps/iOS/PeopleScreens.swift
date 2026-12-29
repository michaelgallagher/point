import IndexKit
import SwiftUI
import VaultKit

/// Everyone the notes name: those in the newest notes, then all of them, by name or surname,
/// with letters down the side to jump to, or by how many notes name them. Then the names that
/// are plainly no one's, and what else is in the vault's folder for people.
struct PeopleScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @AppStorage("peopleSort") private var order = PeopleSort.name
    @AppStorage("showsOtherNames") private var showsOtherNames = false

    var body: some View {
        let people = store.vaultPeople, index = store.peopleIndex, others = others(than: people)
        let organisations = index.others(by: order), lettered = index.lettered(by: order)
        List {
            // (In a short list they'd only be there twice.)
            if people.people.count > 12 {
                Section("Lately") {
                    ForEach(people.lately(5)) { person in link(person.name, date: person.last) }
                }
            }
            if order == .mentions {
                Section("Most mentioned") { ForEach(index.people(by: order), id: \.self) { link($0, counts: true) } }
            } else {
                ForEach(lettered.letters, id: \.self) { letter in
                    Section(letter) { ForEach(lettered.names(under: letter), id: \.self) { link($0) } }
                        .sectionIndexLabel(Text(letter))
                }
            }
            if !organisations.isEmpty {
                Section {
                    FoldingRow(title: "Organisations and others", count: organisations.count, isOpen: $showsOtherNames)
                    if showsOtherNames { ForEach(organisations, id: \.self) { link($0, counts: order == .mentions) } }
                }
            }
            if !others.isEmpty {
                Section("Notes") { ForEach(others) { NoteLink(note: $0, inFolder: true) } }
            }
        }
        .listSectionIndexVisibility(order != .mentions && people.people.count > 30 ? .visible : .hidden)
        .pageTitle(store.look(of: .people).title)
        .overlay { if people.people.isEmpty { ContentUnavailableView("No people", systemImage: "person.2",
            description: Text("Those in a note’s people property show here.")) } }
    }

    private func link(_ name: String, date: Date? = nil, counts: Bool = false) -> some View {
        NavigationLink(value: Route.person(name)) {
            HStack {
                Text(title(name))
                if let detail = date.map({ HomeScreen.day(for: $0) }) ?? (counts ? store.vaultPeople.person(named: name)?.count.formatted() : nil) {
                    Spacer(minLength: 8)
                    Text(detail).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        .homePlaceMenu(.person(name))
    }

    /// Sorted by it, their surname stands out.
    private func title(_ name: String) -> AttributedString {
        var title = AttributedString(name)
        if order == .surname, let surname = store.peopleIndex.surnames[name], let range = title.range(of: surname, options: .backwards) {
            title[range].font = .body.weight(.semibold)
        }
        return title
    }

    /// The notes in the people folder that aren't anyone's.
    private func others(than people: VaultPeople) -> [Note] {
        guard let folder = store.peopleFolder else { return [] }
        let own = Set(people.people.compactMap(\.note))
        return store.notes(in: folder).filter { !own.contains($0.id) }
    }
}

/// How People is sorted, at its top right.
struct PeopleMenu: View {
    @AppStorage("peopleSort") private var order = PeopleSort.name

    var body: some View {
        Menu("Sort by", systemImage: "arrow.up.arrow.down") {
            Picker("Sort by", selection: $order) {
                Text("Name").tag(PeopleSort.name)
                Text("Surname").tag(PeopleSort.surname)
                Text("Most mentioned").tag(PeopleSort.mentions)
            }
            .pickerStyle(.inline)
        }
        .menuOrder(.fixed)
    }
}

/// A row that shows or hides those under it.
private struct FoldingRow: View {
    let title: String
    let count: Int
    @Binding var isOpen: Bool

    var body: some View {
        Button { withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .default) { isOpen.toggle() } } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                Text(count.formatted()).foregroundStyle(.secondary).monospacedDigit()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(isOpen ? "Hides them" : "Shows them")
    }
}

/// Someone's page, as on the Mac: their own note, the notes with them and by them, then those
/// that only mention them, in the chosen order.
struct PersonScreen: View {
    @EnvironmentObject private var store: PhoneStore
    let name: String
    @State private var showsAllWith = false
    @State private var showsAllBy = false
    @State private var showsMentions = false
    /// Nil until they've been looked for.
    @State private var mentioning: [Note.ID]?

    private static let folded = 5

    var body: some View {
        let person = store.vaultPeople.person(named: name)
        let shown = person?.name ?? name
        let byID = Dictionary(store.notes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let found = { (ids: [Note.ID]) in ids.compactMap { byID[$0] }.sorted(by: store.sort) }
        let mentions = found(mentioning ?? [])
        List {
            if let note = person?.note.flatMap({ byID[$0] }) {
                Section {
                    NavigationLink(value: Route.note(note.id)) { PlaceRow(title: "\(shown)’s note", symbol: "person.text.rectangle", count: nil) }
                }
            }
            notes(found(person?.with ?? []), title: "With \(shown)", showsAll: $showsAllWith)
            notes(found(person?.by ?? []), title: "By \(shown)", showsAll: $showsAllBy)
            if !mentions.isEmpty {
                Section {
                    FoldingRow(title: "Mentioned in", count: mentions.count, isOpen: $showsMentions)
                    if showsMentions { ForEach(mentions) { NoteLink(note: $0) } }
                }
            }
        }
        .pageTitle(shown)
        .task(id: store.indexUpdates) {
            guard let person = store.vaultPeople.person(named: name) else { return }
            mentioning = await store.mentions(of: person)
        }
        .overlay {
            if person?.note == nil, person?.with.isEmpty != false, person?.by.isEmpty != false, mentioning?.isEmpty != false {
                ContentUnavailableView("No notes", systemImage: "person")
            }
        }
    }

    @ViewBuilder private func notes(_ notes: [Note], title: String, showsAll: Binding<Bool>) -> some View {
        if !notes.isEmpty {
            // (No "Show all" for one more.)
            let isCut = !showsAll.wrappedValue && notes.count > Self.folded + 1
            Section(title) {
                ForEach(isCut ? Array(notes.prefix(Self.folded)) : notes) { NoteLink(note: $0) }
                if isCut { Button("Show all \(notes.count)") { showsAll.wrappedValue = true } }
            }
        }
    }
}
